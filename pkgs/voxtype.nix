{pkgs, inputs}: let
  upstream = inputs.nix-ai.packages.${pkgs.stdenv.hostPlatform.system}.voxtype;
in upstream.overrideAttrs (old: {
  cargoBuildFeatures = (old.cargoBuildFeatures or []) ++ ["gpu-vulkan"];
  doCheck = true;
  cargoTestFlags = ["--lib" "transcribe::whisper::tests"];
  nativeBuildInputs = (old.nativeBuildInputs or []) ++ [pkgs.shaderc];
  buildInputs = (old.buildInputs or []) ++ [pkgs.vulkan-headers pkgs.vulkan-loader];
  patches = (old.patches or []) ++ [./voxtype-whisper.patch ./voxtype-modifier-guard.patch];
  postInstall = old.postInstall + ''
    wrapProgram $out/bin/voxtype \
      --prefix LD_LIBRARY_PATH : ${pkgs.lib.makeLibraryPath [pkgs.vulkan-loader]} \
      --set GGML_VK_VISIBLE_DEVICES 0 \
      --set GGML_VK_DISABLE_HOST_VISIBLE_VIDMEM 1
  '';
  passthru = (old.passthru or {}) // {
    trialModel = pkgs.fetchurl {
      name = "ggml-large-v3-turbo-q5_0.bin";
      url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/98aa99a0a9db05ae2342309f5096248665f7cba3/ggml-large-v3-turbo-q5_0.bin";
      hash = "sha256:394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2";
    };
  };
})
