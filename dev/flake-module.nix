{
  inputs,
  self,
  ...
}:
{
  imports = [
    inputs.devshell.flakeModule
    inputs.treefmt-nix.flakeModule
  ];

  perSystem =
    {
      pkgs,
      system,
      lib,
      ...
    }:
    let
      pins = import ../pins.nix;
      all = self.packages.${system}.agent-skills-nhooey-microsoft-all;
      skillDrvs = removeAttrs self.packages.${system} [
        "agent-skills-nhooey-microsoft-all"
        "default"
      ];

      # Asserts the aggregate shape that every downstream relies on:
      # one directory per pinned skill, each with a top-level SKILL.md whose YAML
      # frontmatter parses, carries `name:`, and matches the directory.
      # Silent corruption is worse than a noisy failure here. yq-go parses
      # the frontmatter.
      skillsValid =
        pkgs.runCommand "skills-valid"
          {
            nativeBuildInputs = [
              pkgs.python3
              pkgs.yq-go
            ];
            inherit all;
            expectedCount = toString (lib.length (lib.attrNames pins.skills));
            expected = lib.concatStringsSep "\n" (lib.attrNames pins.skills);
          }
          ''
            python3 ${../scripts/check_skills.py} \
              "$all/share/claude-skills" \
              "$expectedCount" \
              <(printf '%s\n' "$expected" | sort)
            touch $out
          '';

      # The repository's own commands as one tool, on the dev shell's PATH.
      skills-dev = pkgs.writeShellApplication {
        name = "skills-dev";
        runtimeInputs = [
          pkgs.git
          pkgs.python3
          pkgs.yq-go
        ];
        text = ''
          exec python3 ${../scripts/skills_dev.py} "$@"
        '';
      };

      # Unit tests for the scripts' pure cores, plus the pin rewrite run
      # against the real pins.nix, and the packaged skills-dev
      # answering --help.
      scriptsTests =
        pkgs.runCommand "scripts-tests"
          {
            nativeBuildInputs = [
              pkgs.python3
              pkgs.yq-go
            ];
            src = lib.fileset.toSource {
              root = ../.;
              fileset = lib.fileset.unions [
                ../scripts
                ../tests
                ../pins.nix
              ];
            };
          }
          ''
            PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover \
              --start-directory "$src/tests" --verbose
            ${lib.getExe skills-dev} --help >/dev/null
            touch $out
          '';
    in
    {
      checks = {
        skills-valid = skillsValid;
        scripts-tests = scriptsTests;
      }
      // (lib.mapAttrs' (n: v: lib.nameValuePair "skill-${n}" v) skillDrvs);

      treefmt = {
        projectRootFile = "flake.nix";
        programs.nixfmt.enable = true;
        programs.shfmt.enable = true;
        settings.formatter.markdown-sentence-per-line = {
          command = pkgs.lib.getExe inputs.document-skills.packages.${system}.markdown-sentence-per-line;
          includes = [ "*.md" ];
        };
      };

      devshells.default = {
        name = "nix-microsoft-skills";
        motd = ''
          {bold}{14}nix-microsoft-skills{reset}
          Run {bold}menu{reset} to list available commands.
        '';
        packages = [
          pkgs.gh
          pkgs.jq
          pkgs.nixfmt
          pkgs.shfmt
          pkgs.shellcheck
          pkgs.python3
          pkgs.yq-go
        ];
        commands = [
          # ci
          {
            category = "ci";
            name = "check";
            help = "Run nix flake check";
            command = ''nix flake check "$@"'';
          }

          # dev
          {
            category = "dev";
            name = "fmt";
            help = "Format the tree with treefmt";
            command = ''nix fmt "$@"'';
          }
          {
            category = "dev";
            name = "skills-dev";
            help = "build: build skill packages; test: run the scripts' unit tests; bump: compare pins with GitHub (--apply rewrites)";
            package = skills-dev;
          }

          # maintenance
          {
            category = "maintenance";
            name = "update-flake";
            help = "Update flake.lock inputs";
            command = ''nix flake update "$@"'';
          }
        ];
      };
    };
}
