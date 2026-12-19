# xurl (official X API CLI) from the upstream static release.
# Not in nixpkgs (pinned or unstable). Upstream builds linux/amd64 with
# CGO_ENABLED=1 and `zig cc -target x86_64-linux-musl -static -lunwind` to
# link chat-xdk's prebuilt Rust musl archive for `xurl chat`; building from
# source with CGO_ENABLED=0 strips `xurl chat` to a stub. The release binary
# is fully statically linked and runs on NixOS without patchelf.
# To update: bump version, then take the xurl_Linux_x86_64.tar.gz sha256 from
# xurl_<version>_checksums.txt (`nix hash convert --hash-algo sha256 --to sri <hex>`).
{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "xurl";
  version = "1.3.4";

  src = fetchurl {
    url = "https://github.com/xdevplatform/xurl/releases/download/v${finalAttrs.version}/xurl_Linux_x86_64.tar.gz";
    hash = "sha256-kwuT5J1GZkuHIPvas9FnBWQbqMDCMrL3K3Oc5jX1fkM=";
  };

  sourceRoot = ".";
  nativeBuildInputs = [ installShellFiles ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 xurl $out/bin/xurl
    installShellCompletion --cmd xurl \
      --bash <($out/bin/xurl completion bash) \
      --fish <($out/bin/xurl completion fish) \
      --zsh <($out/bin/xurl completion zsh)
    runHook postInstall
  '';

  meta = {
    description = "Official curl-like CLI for the X API";
    homepage = "https://github.com/xdevplatform/xurl";
    license = lib.licenses.mit;
    mainProgram = "xurl";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
