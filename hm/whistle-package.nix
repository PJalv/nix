{pkgs}: let
  wheel = pkgs.fetchurl {
    url = "https://huggingface.co/Cactus-Compute/needle3/resolve/c7c415a3d1b3d929014bc6e866d51ebb971f7089/python/cactus_needle-3.1.0-py3-none-manylinux2014_x86_64.whl";
    hash = "sha256-oPwvaC7xhSXU0YWDCBrDHB9vIRq+bAs77kSBHtfgNH4=";
  };
  model = pkgs.fetchurl {
    url = "https://huggingface.co/Cactus-Compute/whistle/resolve/b358ddadd89b7a713b5aa131f23032d3cca1b251/whistle.cact";
    hash = "sha256-tuAvBIVorF0BogQlVsZYBh5pmsvAqioUOfUvPUYd/+s=";
  };
  engine = pkgs.stdenvNoCC.mkDerivation {
    pname = "needle-whistle-engine";
    version = "3.1.0";
    src = wheel;
    nativeBuildInputs = [pkgs.unzip pkgs.autoPatchelfHook];
    buildInputs = [pkgs.stdenv.cc.cc.lib];
    dontUnpack = true;
    installPhase = ''
      mkdir -p $out/lib
      unzip -p $src needle/libneedle3.so > $out/lib/libneedle3.so
    '';
  };
in pkgs.writeShellApplication {
  name = "whistle-server";
  runtimeInputs = [pkgs.python3];
  text = ''
    export NEEDLE_TELEMETRY=0 DO_NOT_TRACK=1
    exec python3 ${./scripts/whistle-server.py} \
      --library ${engine}/lib/libneedle3.so --model ${model} "$@"
  '';
}
