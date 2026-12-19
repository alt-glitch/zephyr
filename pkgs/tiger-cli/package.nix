# Tiger CLI (Tiger Data / TimescaleDB cloud) from the upstream release.
# Built from source this needs go >= 1.27.3, newer than the pinned nixpkgs
# go_1_27, so this uses the release binary. Upstream builds it with
# CGO_ENABLED=0, so it is static and runs on NixOS without patchelf.
# To update: bump version, then take the hash from the release's .sha256 file
# (`nix hash convert --hash-algo sha256 --to sri <hex>`).
{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "tiger-cli";
  version = "0.28.0";

  src = fetchurl {
    url = "https://github.com/timescale/tiger-cli/releases/download/v${finalAttrs.version}/tiger-cli_Linux_x86_64.tar.gz";
    hash = "sha256-BYz8ZNLcXW100jKAKRa/SGGIwhvHLPOZ8dx2f/mGLxU=";
  };

  sourceRoot = ".";
  nativeBuildInputs = [ installShellFiles ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 tiger $out/bin/tiger
    installShellCompletion --cmd tiger \
      --bash completions/tiger.bash \
      --fish completions/tiger.fish \
      --zsh completions/tiger.zsh
    runHook postInstall
  '';

  meta = {
    description = "Command-line interface for Tiger Data cloud services";
    homepage = "https://github.com/timescale/tiger-cli";
    license = lib.licenses.asl20;
    mainProgram = "tiger";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
