use std::{env, time::Instant};
use voxtype::{config::load_config, transcribe::{whisper::WhisperTranscriber, Transcriber}};
use whisper_rs::{FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = env::args().collect();
    let config = load_config(Some(std::path::Path::new(&args[1])))?;
    let mut reader = hound::WavReader::open(&args[2])?;
    assert_eq!(reader.spec().sample_rate, 16000);
    assert_eq!(reader.spec().channels, 1);
    assert_eq!(reader.spec().bits_per_sample, 16);
    let samples: Vec<f32> = reader.samples::<i16>().map(|s| s.map(|v| v as f32 / 32768.0)).collect::<Result<_, _>>()?;
    if args.get(3).map(String::as_str) == Some("production") {
        let start = Instant::now();
        let transcriber = WhisperTranscriber::new(&config.whisper)?;
        println!("model_load_ms={:.3}", start.elapsed().as_secs_f64() * 1000.0);
        for run in 0..5 {
            let start = Instant::now();
            let text = transcriber.transcribe(&samples)?;
            println!("production run={run} inference_ms={:.3} text={text:?}", start.elapsed().as_secs_f64() * 1000.0);
        }
        return Ok(());
    }
    let mut context_params = WhisperContextParameters::default();
    context_params.gpu_device(0).flash_attn(config.whisper.flash_attention);
    let start = Instant::now();
    let context = WhisperContext::new_with_params(&config.whisper.model, context_params)?;
    println!("model_load_ms={:.3}", start.elapsed().as_secs_f64() * 1000.0);
    for run in 0..8 {
        let no_timestamps = run % 4 == 1 || run % 4 == 2;
        let start = Instant::now();
        let mut state = context.create_state()?;
        let state_ms = start.elapsed().as_secs_f64() * 1000.0;
        let mut params = FullParams::new(SamplingStrategy::Greedy { best_of: 1 });
        params.set_language(Some("en"));
        params.set_translate(false);
        params.set_n_threads(8);
        params.set_print_special(false);
        params.set_print_progress(false);
        params.set_print_realtime(false);
        params.set_print_timestamps(false);
        params.set_no_timestamps(no_timestamps);
        params.set_suppress_blank(true);
        params.set_suppress_nst(true);
        params.set_no_context(true);
        params.set_single_segment(samples.len() < 480000);
        if let Some(prompt) = &config.whisper.initial_prompt {
            params.set_initial_prompt(prompt);
        }
        let start = Instant::now();
        state.full(params, &samples)?;
        let full_ms = start.elapsed().as_secs_f64() * 1000.0;
        let mut text = String::new();
        for segment in state.as_iter() {
            text.push_str(segment.to_str()?);
        }
        println!("paired run={run} no_timestamps={no_timestamps} state_ms={state_ms:.3} full_ms={full_ms:.3} text={:?}", text.trim());
    }
    let mut state = context.create_state()?;
    let start = Instant::now();
    state.pcm_to_mel(&samples, 8)?;
    println!("profile standalone_mel_ms={:.3}", start.elapsed().as_secs_f64() * 1000.0);
    let start = Instant::now();
    state.encode(0, 8)?;
    println!("profile standalone_encode_ms={:.3}", start.elapsed().as_secs_f64() * 1000.0);
    Ok(())
}
