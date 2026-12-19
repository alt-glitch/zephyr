{ config, pkgs, ... }:
let
  caBundle.SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
in
{
  imports = [
    ./cli.nix
    ./dev.nix
    ./agents.nix
    ./services.nix
    ./shell.nix
    ./devstack.nix
    ./memory.nix
  ];

  home.username = "sidbin";
  home.homeDirectory = "/home/sidbin";
  home.stateVersion = "24.11";
  programs.home-manager.enable = true;

  # zsh is HM-owned too (home/shell.nix). bash/fish are unused.

  # Let agents find the rest of the home without guessing.
  home.sessionVariables = {
    ZEPHYR_HOME = "${config.home.homeDirectory}/zephyr";
  } // caBundle;

  # uv-managed CPython (python-build-standalone) looks for /etc/ssl/cert.pem and
  # hashed links in /etc/ssl/certs; NixOS provides neither, so TLS verification
  # fails with an empty trust store. Point OpenSSL at the system bundle, for
  # login shells and for systemd user services (the Hermes service included).
  systemd.user.sessionVariables = caBundle;
}
