# Own Pandeck gateway (edge + vault as pandeck-gateway) and a second Pandeck
# instance in gateway client mode, for the standalone client-mode test
# (Task-1604). The production instance stays in local mode until Task-1611.
#
# Needs a Pandeck pin at or after 05ed2d2 (#452).
#
# Both names resolve through the existing *.pa.codecluster.net wildcard DNS
# record; certificates come from the global DNS-01 issuer.
{ config, lib, ... }:
let
  pa = config.services.personal-assistant;
  prod = config.systemd.services.personal-assistant;
  gatewayHost = "gw.pa.codecluster.net";
  clientHost = "client.pa.codecluster.net";
  googleClientId = "602439754432-ln37ljctk9ckcaf5iptflmfsh5jf997o.apps.googleusercontent.com";
  # The existing Google OAuth client (contract U1). sops-nix renders it
  # root-owned 0400 under /run/secrets; the units read it via LoadCredential.
  googleSecret = config.sops.secrets.personal_assistant_google_oauth_client_secret.path;
in
{
  services.personal-assistant.ownGateway = {
    enable = true;
    uid = 980;
    gid = 980;
    ui = {
      enable = true;
      publicOrigin = "https://${gatewayHost}";
      oidc = {
        clientId = googleClientId;
        clientSecretFile = googleSecret;
      };
      # The Google client sits in the Castlabs Workspace project, so sign-in
      # (and relay enrollment, which uses the sole allowed email) is the
      # Castlabs account.
      allow.emails = [ "thasso.griebel@castlabs.com" ];
      githubPersonalTokens = true;
      # Key cards for Context7 and Brave web search (#440, pin >= e7a1a91).
      context7 = true;
      braveSearch = true;
      # Paste the current Slack user token (xoxp-) on the page (#441, U8).
      slackUserTokens = true;
      # Tempo token card and the gateway's tempo.api (#446, pin >= 6f82c21).
      tempo = true;
      # Forgejo token card for this host's Forgejo (#452, pin >= 05ed2d2).
      forgejo.baseUrl = "https://git.codecluster.net";
      atlassian.site = "castlabs.atlassian.net";
    };
    google = {
      clientId = googleClientId;
      clientSecretFile = googleSecret;
    };
  };

  # Relay + automatic enrollment. Production stays local (applyToServer off),
  # so the git overlay below reaches only the second instance. https GitHub
  # fetches go through the gateway's PAT route (#445); pushes only for
  # repositories under pushOwners.
  services.personal-assistant.gatewayClient = {
    enable = true;
    git = {
      enable = true;
      pushOwners = [ "thasso" ];
    };
  };

  # The module's units keep restartIfChanged = false, so a switch leaves them on
  # the old package; deploys restart them with the app. pandeck-client is ours
  # and restarts on the switch itself.
  services.my-pandeck-deploy.companionUnits = [
    "pandeck-vault.service"
    "pandeck-gateway-edge.service"
    "pandeck-relay.service"
  ];

  # Gateway page behind Caddy; the edge serves TLS with its own self-signed
  # localhost pair.
  services.caddy.virtualHosts.${gatewayHost}.extraConfig = ''
    reverse_proxy https://127.0.0.1:${toString pa.ownGateway.ui.port} {
      transport http {
        tls_server_name localhost
        tls_trust_pool file ${pa.ownGateway.stateDir}/ui-tls/cert.pem
      }
    }
  '';

  # Second instance, fresh DATA_DIR (contract U6). Not wanted by boot: start
  # by hand with `sudo systemctl start pandeck-client`.
  systemd.services.pandeck-client = {
    description = "Pandeck second instance for gateway client tests";
    after = [ "pandeck-relay.service" ];
    wants = [ "pandeck-relay.service" ];
    inherit (prod) path;
    enableDefaultPath = false;
    environment =
      (builtins.removeAttrs prod.environment [
        "ASSISTANT_GATEWAY_SOCKET"
        "ASSISTANT_GATEWAY_PORT"
        "ASSISTANT_PUBLIC_BASE_URL"
        "ASSISTANT_DEV_TUNNEL_DOMAIN"
        "APNS_CREDENTIAL_FILE"
        "ASSISTANT_STT_MODEL_DIR"
        "ASSISTANT_STT_STREAMING_MODEL_DIR"
        "ASSISTANT_TTS_PYTHON"
        "ASSISTANT_TTS_MODEL_DIR"
      ])
      // pa.gatewayClient.environment
      // {
        DATA_DIR = "/home/thasso/pa-data-client";
        ASSISTANT_PORT = "8796";
        ASSISTANT_ALLOWED_ORIGINS = "https://${clientHost}";
        ASSISTANT_GATEWAY = "0";
        ASSISTANT_BACKGROUND_FETCH = "0";
        ASSISTANT_BACKGROUND_PR_SYNC = "0";
        ASSISTANT_SLACK_APP_DISABLED = "1";
        ASSISTANT_STT_DISABLED = "1";
      };
    serviceConfig = {
      User = pa.user;
      ExecStart = lib.getExe pa.package;
      WorkingDirectory = pa.workingDir;
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStopSec = "2min";
    };
  };

  services.caddy.virtualHosts.${clientHost}.extraConfig = ''
    reverse_proxy localhost:8796
  '';

  # devbox is its own client: reach both names over loopback.
  networking.hosts."127.0.0.1" = [ gatewayHost clientHost ];
}
