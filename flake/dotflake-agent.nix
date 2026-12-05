# Host side of the agent VM transport (see docs/agent-vms.md).
{
  lib,
  runCommand,
  python3,
  git,
}:
runCommand "dotflake-agent" { } ''
  mkdir -p "$out/bin" "$out/lib"
  cp ${../scripts/agent-state.py} "$out/lib/dotflake_agent_state.py"
  substitute ${../scripts/dotflake-agent.py} "$out/bin/dotflake-agent" \
    --replace-fail '#!/usr/bin/env python3' '#!${python3}/bin/python3' \
    --replace-fail '@git@' '${git}/bin/git' \
    --replace-fail '@modulePath@' "$out/lib" \
    --replace-fail '@runtimePath@' '${lib.makeBinPath [ git ]}'
  chmod +x "$out/bin/dotflake-agent"
''
