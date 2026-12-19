# shot-scraper 1.12 (adds `shot-scraper video` storyboard recording from 1.10+).
# Pinned nixpkgs carries 1.9.1 (pre-video) and does not wire Playwright browsers,
# so `shot-scraper` would ask for `shot-scraper install` and download unpatched
# binaries on NixOS. Wrap with Nix-patched Chromium, chromium-headless-shell and
# Playwright's ffmpeg, plus system ffmpeg on PATH for `shot-scraper video --mp4`.
# To update: bump version/tag and compute the SRI hash via
# `nix store prefetch-file --unpack https://github.com/simonw/shot-scraper/archive/refs/tags/<ver>.tar.gz`.
# Drop the version/src/pydantic override once the nixpkgs pin reaches >= 1.12.
{
  lib,
  fetchFromGitHub,
  installShellFiles,
  shot-scraper,
  python3Packages,
  playwright-driver,
  ffmpeg,
}:
let
  playwrightBrowsers = playwright-driver.browsers.override {
    withFirefox = false;
    withWebkit = false;
  };
in
shot-scraper.overridePythonAttrs (prev: {
  version = "1.12";

  src = fetchFromGitHub {
    owner = "simonw";
    repo = "shot-scraper";
    tag = "1.12";
    hash = "sha256-6Ab8BsxBxPnNS1728rQ3R8lH4Al+DJnnG5Kx0zYZ7OY=";
  };

  nativeBuildInputs = (prev.nativeBuildInputs or [ ]) ++ [
    installShellFiles
  ];

  dependencies = (prev.dependencies or [ ]) ++ [
    python3Packages.pydantic
  ];

  makeWrapperArgs = (prev.makeWrapperArgs or [ ]) ++ [
    "--set-default"
    "PLAYWRIGHT_BROWSERS_PATH"
    "${playwrightBrowsers}"
    "--suffix"
    "PATH"
    ":"
    "${lib.makeBinPath [ ffmpeg ]}"
  ];

  postFixup = (prev.postFixup or "") + ''
    installShellCompletion --cmd shot-scraper \
      --bash <(_SHOT_SCRAPER_COMPLETE=bash_source $out/bin/shot-scraper) \
      --fish <(_SHOT_SCRAPER_COMPLETE=fish_source $out/bin/shot-scraper) \
      --zsh <(_SHOT_SCRAPER_COMPLETE=zsh_source $out/bin/shot-scraper)
  '';

  meta = (prev.meta or { }) // {
    description = "CLI utility for taking screenshots of websites, recording video demos and scraping sites using JavaScript";
    changelog = "https://github.com/simonw/shot-scraper/releases/tag/1.12";
  };
})
