{ pkgs }:
{
  source,
  target,
  mode ? "644",
}:
''
  f="$HOME/${target}"
  if [ -L "$f" ] || [ ! -s "$f" ]; then
    ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$f")"
    ${pkgs.coreutils}/bin/rm -f "$f"
    ${pkgs.coreutils}/bin/install -m ${mode} ${source} "$f"
  fi
''
