{ ... }:
{
  programs.eza = {
    enable = true;
    enableBashIntegration = false;
    icons = "auto";
    git = true;
  };

  programs.bash = {
    enable = true;
    shellAliases = {
      eza = "eza --icons auto --git";
      l = "ls -alh";
      la = "eza -a";
      ll = "eza -l";
      lla = "eza -la";
      ls = "eza";
      lt = "eza --tree";
      # nrs/nrt/nrb are commands, not aliases (modules/home/cli.nix).
    };

    # Same prompt as the old zsh one: cwd, then the repo/worktree, branch
    # and commit, then `$ ` on the next line. Bash re-runs the $(...) in PS1
    # on every prompt, so it follows the repo you're in. The colors come out
    # of a function, so they're wrapped in \001...\002 (the runtime form of
    # \[...\]) to keep line editing right.
    #
    # One `git status --branch` supplies branch and commit (no untracked or
    # submodule scan, no index lock); a second git call, only inside a repo,
    # gets the worktree name. The upstream URL is gone from the prompt: it
    # cost two more git processes.
    initExtra = ''
      _git_prompt_info() {
        local line l branch oid sha worktree info
        local c_mag=$'\001\e[35m\002' c_grn=$'\001\e[32m\002' \
              c_yel=$'\001\e[33m\002' c_off=$'\001\e[0m\002'

        line=$(GIT_OPTIONAL_LOCKS=0 git status --porcelain=v2 --branch \
          --untracked-files=no --ignore-submodules=all 2>/dev/null) || return
        while IFS= read -r l; do
          case "$l" in
            "# branch.oid "*) oid=''${l#\# branch.oid } ;;
            "# branch.head "*) branch=''${l#\# branch.head } ;;
          esac
        done <<< "$line"
        [ -n "$branch" ] || return
        [ "$oid" = "(initial)" ] && oid=""
        sha=''${oid:0:7}
        if [ "$branch" = "(detached)" ]; then
          branch="detached:$sha"
        fi
        worktree=$(basename "$(GIT_OPTIONAL_LOCKS=0 git rev-parse --show-toplevel 2>/dev/null)")

        info="''${c_mag}''${worktree}''${c_off} ''${c_grn}''${branch}''${c_off}@''${c_yel}''${sha}''${c_off}"
        printf ' (%s)' "$info"
      }

      PS1='\w$(_git_prompt_info)\n\$ '
    '';
  };
}
