#!/bin/bash
# What a pane of the rig's Herdr shows (the server's SHELL): the agent's
# title as the terminal title (Herdr's agent title), and a few quiet lines,
# never a shell prompt (it would show user@host).
printf '\033]0;%s\007' "${PANE_TITLE:-agent}"
printf '\033[2J\033[H\n'
printf '  \033[1m%s\033[0m\n\n' "${PANE_TITLE:-agent}"
IFS='|' read -r -a lines <<< "${PANE_BODY:-}"
for l in "${lines[@]}"; do printf '  %s\n' "$l"; done
exec sleep 36000
