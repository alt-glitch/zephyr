{ pkgs, inputs, ... }:
let
  # Vendor deploy CLIs always run the newest published release: each call
  # resolves `<package>@latest` on npm (cached under ~/.npm/_npx), so there is
  # no pin to bump. nixpkgs lags these tools or lacks them (vercel).
  latestNpmCli =
    name: package:
    pkgs.writeShellScriptBin name ''
      export PATH=${pkgs.nodejs}/bin:$PATH
      exec npx --yes ${package}@latest "$@"
    '';
in
{
  # Everything that used to live in the imperative `nix profile`.
  home.packages = with pkgs; [
    bat
    delta
    eza
    fd
    fzf
    jq
    yq-go
    lazygit
    ripgrep
    zoxide
    mcfly
    meslo-lgs-nf
    dust # du, but readable — used by the disk audits
    duf
    hyperfine
    sqlite # sqlite3 CLI for inspecting hermes state.db and triage DBs
    ffmpeg # torrential web: converts MKV/audio; shot-scraper video --mp4: WebM -> MP4
    mpv # torrential play: media player for videos that are still downloading
    inputs.codex-cli-nix.packages.${pkgs.stdenv.hostPlatform.system}.default
    inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.default # pi: Pi coding agent CLI
    (pkgs.callPackage ../pkgs/shot-scraper/package.nix { }) # shot-scraper 1.12: screenshots, JS scraping, video storyboards
    (pkgs.callPackage ../pkgs/tiger-cli/package.nix { }) # tiger: Tiger Data (TimescaleDB cloud) CLI
    (pkgs.callPackage ../pkgs/xurl/package.nix { }) # xurl: official X API CLI
    (latestNpmCli "railway" "@railway/cli") # railway: Railway deploys (old artifacts service)
    (latestNpmCli "vercel" "vercel") # vercel: Portal env vars and deploys
    (latestNpmCli "wrangler" "wrangler") # wrangler: Cloudflare Workers, D1, R2
  ];

  # Nix pins these CLIs; their startup update checks can't replace binaries in
  # /nix/store. Bump tiger-cli in pkgs/tiger-cli/package.nix and pi via
  # `nix flake update pi`.
  home.sessionVariables = {
    TIGER_VERSION_CHECK = "false";
    PI_SKIP_VERSION_CHECK = "1";
  };

  fonts.fontconfig.enable = true;
}
