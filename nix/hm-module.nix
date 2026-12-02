self: {
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.programs.reviewwatcher;
  json = pkgs.formats.json {};

  label = "app.reviewwatcher";
  configDir = "${config.home.homeDirectory}/.config/reviewwatcher";
  logFile = "${config.home.homeDirectory}/Library/Logs/reviewwatcher.log";
  executable = "${cfg.package}/Applications/ReviewWatcher.app/Contents/MacOS/ReviewWatcher";

  toolPath = lib.concatStringsSep ":" [
    (lib.makeBinPath cfg.extraPackages)
    # twg installs itself here rather than through Nix.
    "${config.home.homeDirectory}/.local/bin"
    "${config.home.profileDirectory}/bin"
    "/etc/profiles/per-user/${config.home.username}/bin"
    "/run/current-system/sw/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];

  managed = json.generate "reviewwatcher-config.json" (lib.recursiveUpdate cfg.settings {
    features = {inherit (cfg.features) epic argo roulette updates;};
    jira.cli = cfg.jiraCli;
  });

  # The settings window rewrites config.json, so it stays a mutable file: every activation
  # merges the Nix-managed keys over it, and the keys left out keep whatever the app saved.
  # host/username and jira.site/email are read from glab and acli when nothing sets them,
  # the way install.sh does.
  merge = pkgs.writeShellApplication {
    name = "reviewwatcher-merge-config";
    runtimeInputs = [pkgs.jq pkgs.gawk pkgs.coreutils];
    text = ''
      export PATH="$PATH:${toolPath}"
      dir=${lib.escapeShellArg configDir}
      file="$dir/config.json"
      mkdir -p "$dir"
      [ -s "$file" ] || printf '{}\n' >"$file"

      tmp=$(mktemp "$file.XXXXXX")
      if ! jq -s '.[0] * .[1]' "$file" ${managed} >"$tmp"; then
        echo "reviewwatcher: $file is not valid JSON, leaving it alone" >&2
        rm -f "$tmp"
        exit 0
      fi

      if [ -z "$(jq -r '.username // empty' "$tmp")" ]; then
        host=$(jq -r '.host // "gitlab.com"' "$tmp")
        username=$(GITLAB_HOST="$host" glab api user 2>/dev/null | jq -r '.username // empty' || true)
        if [ -n "$username" ]; then
          jq --arg u "$username" --arg h "$host" '.username = $u | .host = $h' "$tmp" >"$tmp.next" && mv "$tmp.next" "$tmp"
          echo "reviewwatcher: watching @$username on $host"
        else
          echo "reviewwatcher: no GitLab username; run 'glab auth login' or set programs.reviewwatcher.settings.username" >&2
        fi
      fi

      if [ "$(jq -r '.features.epic' "$tmp")" = true ] && [ -z "$(jq -r '.jira.site // empty' "$tmp")" ]; then
        cli=${lib.escapeShellArg cfg.jiraCli} site="" email="" login="acli jira auth login"
        if [ "$cli" = twg ]; then
          login="twg login"
          # The default profile of the active environment, as twg itself picks it.
          profile=$(twg -o json --output-summary none auth profile list 2>/dev/null \
            | jq -c '.data | .defaults[.activeEnvironment] as $id | .profiles[] | select(.id == $id)' || true)
          site=$(jq -r '.site // empty' <<<"$profile" 2>/dev/null || true)
          email=$(jq -r '.user // empty' <<<"$profile" 2>/dev/null || true)
        else
          auth=$(acli jira auth status 2>&1 || true)
          site=$(awk '$1 == "Site:" { print $2 }' <<<"$auth")
          email=$(awk '$1 == "Email:" { print $2 }' <<<"$auth")
        fi
        if [ -n "$site" ] && [ -n "$email" ]; then
          jq --arg s "$site" --arg e "$email" '.jira.site = $s | .jira.email = $e' "$tmp" >"$tmp.next" && mv "$tmp.next" "$tmp"
          echo "reviewwatcher: Epic tab reads Jira on $site as $email through ${cfg.jiraCli}"
        else
          echo "reviewwatcher: Epic tab needs '$login', then a rebuild" >&2
        fi
      fi

      if cmp -s "$tmp" "$file"; then
        rm -f "$tmp"
      else
        mv "$tmp" "$file"
        # Features are read at launch, so a changed config takes a restart.
        launchctl kickstart -k "gui/$(id -u)/${label}" 2>/dev/null || true
      fi
    '';
  };
in {
  options.programs.reviewwatcher = {
    enable = lib.mkEnableOption "reviewwatcher, the GitLab review watcher in the menu bar";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "reviewwatcher.packages.\${system}.default";
      description = "The ReviewWatcher app bundle.";
    };

    features = {
      epic = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "The Epic tab, which follows Jira epics through acli and notifies on their changes.";
      };
      argo = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "The Argo tab, which lists and syncs Argo CD applications through argocd.";
      };
      roulette = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "The Ruleta button, the ticket roulette that assigns Jira tickets to a GitLab group's teams.";
      };
      updates = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          The in-app updater, which builds new GitHub releases in place. Off by default:
          it would replace an app Nix installed. Update by bumping the flake input instead.
        '';
      };
    };

    jiraCli = lib.mkOption {
      type = lib.types.enum ["acli" "twg"];
      default = "acli";
      description = ''
        The command line tool the Epic tab (and the roulette) reaches Jira through:
        Atlassian's acli, or twg, the Teamwork Graph CLI. Its login supplies jira.site
        and jira.email when settings leave them out.
      '';
    };

    settings = lib.mkOption {
      inherit (json) type;
      default = {};
      example = lib.literalExpression ''
        {
          notifyOnNewReviewRequest = true;
          notifyOnApprovalRemoved = false;
          celebrateMerges = false;
          notifyOnlyWhen.pipeline = "notFailed";
          jira.notifyOnComment = false;
          roulette.teamsGroup = "acme/teams";
        }
      '';
      description = ''
        Keys merged into ~/.config/reviewwatcher/config.json on every activation; see the
        Configuration table in the README. Keys left out keep what the settings window saved.
      '';
    };

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [];
      example = lib.literalExpression "[pkgs.glab pkgs.argocd]";
      description = ''
        Packages whose bin is put on the agent's PATH, for glab, acli or twg, and argocd. The
        home profile and ~/.local/bin are searched too, so tools already there need not be listed.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isDarwin;
        message = "programs.reviewwatcher is a macOS menu bar app";
      }
    ];

    launchd.agents.reviewwatcher = {
      enable = true;
      config = {
        Label = label;
        ProgramArguments = [executable];
        EnvironmentVariables.PATH = toolPath;
        RunAtLoad = true;
        KeepAlive.SuccessfulExit = false;
        ThrottleInterval = 30;
        StandardOutPath = logFile;
        StandardErrorPath = logFile;
      };
    };

    home.activation.reviewwatcherConfig = lib.hm.dag.entryAfter ["writeBoundary" "setupLaunchAgents"] ''
      run ${lib.getExe merge}
    '';
  };
}
