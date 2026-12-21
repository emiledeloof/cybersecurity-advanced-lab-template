#!/bin/bash
# Lesson 5: back up ~/important-files on web to the borg repo on database.
set -euo pipefail
export BORG_REPO=ssh://csa@172.30.0.15/~/backups
export BORG_PASSCOMMAND="cat $HOME/.borg-passphrase"

borg create --stats --compression lz4 ::'auto-{now:%Y-%m-%d_%H:%M:%S}' "$HOME/important-files"

# Grandfather-father-son retention, only for the automatic archives.
borg prune --list --glob-archives 'auto-*' \
    --keep-minutely 12 --keep-hourly 24 --keep-daily 7 --keep-weekly 4 --keep-monthly 6

borg compact    # actually free the space of pruned archives (borg >= 1.2)
