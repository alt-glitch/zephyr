{ pkgs, tsHost, ... }:
let
  torrentialWebOrigin = "https://${tsHost}:8479";
  # The engine refuses any Host but 127.0.0.1/localhost and any Origin but its own port, and treats
  # any request carrying X-Forwarded-For as a network peer that must pair as a device. The proxy
  # checks Host/Origin/Sec-Fetch-Site itself, admits only glitch's tailnet login (tailscale serve
  # sets Tailscale-User-Login and strips any client-supplied one), and drops Origin and
  # X-Forwarded-For so the engine serves the local web app directly.
  torrentialWebProxyConfig = pkgs.writeText "torrential-web-proxy.Caddyfile" ''
    {
      admin off
      auto_https off
      persist_config off
    }
    http://:47920 {
      bind 127.0.0.1
      @foreign_user {
        not header Tailscale-User-Login alt-glitch@github
      }
      respond @foreign_user 403
      @cross_site header_regexp Sec-Fetch-Site ^(cross-site|same-site)$
      respond @cross_site 403
      @foreign_origin {
        header Origin *
        not header Origin ${torrentialWebOrigin}
      }
      respond @foreign_origin 403
      reverse_proxy 127.0.0.1:47919 {
        header_up Host 127.0.0.1:47919
        header_up -Origin
        header_up -X-Forwarded-For
        flush_interval -1
      }
    }
  '';
in
{
  # torrential engine, kept running for its web app on 127.0.0.1:47919.
  # The binary lives in ~/.local/bin and updates itself; PATH carries ffmpeg for the web player.
  systemd.user.services.torrential = {
    Unit = {
      Description = "torrential engine";
      After = [ "network-online.target" ];
    };
    Service = {
      ExecStart = "%h/.local/bin/torrential daemon run --service";
      Environment = [ "PATH=%h/.nix-profile/bin:/run/current-system/sw/bin" ];
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Fronted by: tailscale serve --bg --https=8479 http://127.0.0.1:47920 (tailnet only).
  systemd.user.services.torrential-web-proxy = {
    Unit = {
      Description = "torrential web app proxy for tailscale serve";
      After = [ "torrential.service" ];
      Wants = [ "torrential.service" ];
    };
    Service = {
      ExecStart = "${pkgs.caddy}/bin/caddy run --adapter caddyfile --config ${torrentialWebProxyConfig}";
      Environment = [ "XDG_DATA_HOME=%h/.local/share" "XDG_CONFIG_HOME=%h/.config" ];
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
