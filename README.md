# Lanyard

Your Mac's notch, for people who build software. Coloured tips show below it so you know it's there, and a tip hangs lower when that badge has something going on. Rest the pointer on it and the badges drop down:

1. **Next meeting** counts down the last 10 minutes and has a Join button.
2. **Agents** shows which Claude Code, Codex and OpenCode sessions are working, finished or waiting for you. Each one shows its title, the step it's on and how long it's been, and a click takes you to its terminal. Any other agent can report itself with one command.
3. **Jobs** tells you when a command passes or fails. Put `notch` in front of it: `notch cargo build`.
4. **Timer** drains the outline of the notch as it runs.
5. **Servers** lists what's running on which port, with Open and Stop.
6. **Music** shows the cover, the song and a squiggly slider you can drag, with play, pause and skip. The badge takes its colours from the cover. While something plays in Spotify or Apple Music, a small badge with the song hangs under the notch. Music in a browser isn't picked up.
7. **Battery** shows what's left and warns you at 20 and 10 percent.

The badge from the logo hangs beside the notch and watches your pointer. It reads along while agents or jobs run, looks startled when something needs you, and drops down with every alert, happy or sad. Point at it to go straight to your agents, then click one to open its terminal. You can hide it in settings.

Other programs can hang badges too. See [Badges from other apps](#badges-from-other-apps). You can also add your own switches and sliders. See [Tools](#tools).

It follows the system's light or dark setting. It hides while an app is full screen and in Mission Control. On a screen without a notch, Lanyard sits under a small black pill at the top.

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download the DMG from the [latest release](https://github.com/blackprince001/lanyard/releases/latest).
2. Open it and drag Lanyard to Applications.
3. Open Lanyard. macOS asks once whether to open an app from the internet; click **Open**. Coloured tips appear under the notch.

## Build

You need macOS 14 or later and the Xcode command line tools. Connecting Claude Code or Codex needs macOS 15.

```sh
./build.sh
open Lanyard.app
```

Move the app to `/Applications` before you connect an agent or install the `notch` command, because both point at the app where it is. If you move it later, do them again.

## Use

- Press ⌃⌥N to open the badges from the keyboard, 1 to 7 to pick one, and Esc to go back.
- Right-click the panel, or use its ••• button, for settings. You can hide the companion, the tips and the song badge there, connect agents, and choose how badges from other apps are laid out.
- `notch` keeps the command's exit code, so `notch make && ./run` works. It runs programs, not shell aliases.

## Other agents

Call `notch agent` from your agent's own hooks:

```sh
notch agent working --from Gemini --title "Fix the login page" --message "Running the tests"
notch agent waiting --from Gemini --message "Wants to run the tests"
notch agent done --from Gemini
notch agent end --from Gemini
```

If the agent quits without saying so, Lanyard notices and clears it.

## Badges from other apps

```sh
notch badge set deploy --from fly --title "Deploying" --progress 0.6
notch badge remove deploy --from fly
```

Lanyard asks before it shows anything from a new source. You can mute, block or forget one later under Connected Apps in the menu. Badges can show text and open links, and never run commands.

Pick a layout under Badges from Other Apps:

- **One Row, Urgent First** keeps anything that needs you big and shrinks the rest to strips once there are more than four.
- **Full-Size Rows** adds up to two rows of full badges.
- **Their Own Page** puts them behind a button at the top.

[docs/PROTOCOL.md](docs/PROTOCOL.md) has the file format, for programs that would rather write it themselves.

## Tools

A tool is a switch or slider in the notch that runs one command, so a small job doesn't need its own app. This one keeps your Mac and its screen awake:

```json
{ "lanyard": 1, "title": "Awake", "icon": "cup.and.saucer.fill", "color": "teal", "switch": { "run": ["/usr/bin/caffeinate", "-d", "-i"] } }
```

Save it as `awake.json` and run `notch tool add awake.json`. Lanyard shows you the exact command and won't run it until you allow it. If the command or a file it names changes, Lanyard asks again. Tools don't get Lanyard's permissions, and they stop when Lanyard does.

[docs/TOOLS.md](docs/TOOLS.md) has the format and what happens when something goes wrong.

## What it touches

- **Agents:** connecting changes one file, and disconnecting undoes it.
  - Claude Code: hooks in `~/.claude/settings.json`. The old file is saved as `settings.json.lanyard-backup`.
  - Codex: hooks in `~/.codex/hooks.json`, with a backup beside it. Codex ignores new hooks until you type `/hooks` and trust them.
  - OpenCode: a plugin at `~/.config/opencode/plugins/lanyard.js`.
  - Lanyard keeps each open session's title, current step and last line in its own folder on this Mac, and deletes them when the session ends. The title comes from Claude Code's transcript, or from the start of your first message. Commands show without their arguments.
- **notch command:** a link at `~/.local/bin/notch`.
- **Jobs, agents and badges:** small files in `~/Library/Application Support/Lanyard`, readable only by you. A job's file has the program and the word after it, never the other arguments, since those can hold passwords.
- **Tools:** their files and a note of what's running, in the same folder. Lanyard runs only the commands you allow.
- **Calendar:** read on this Mac, only after you connect it.

- **Spotify and Music:** both announce song changes on this Mac, which needs no permission. Controlling them does. Click **Allow control** in Music, or press any playback button, and macOS asks once for each app. That also gives the exact position and Apple Music covers.

- **Network:** for Spotify covers, Lanyard sends the song's id to Spotify and downloads the picture. It makes no other requests. Apple Music covers come from the app on your Mac.

## Check it

```sh
swift test
swift run Lanyard --snapshots /tmp/lanyard   # draws every state in light and dark, with sample data
```

## Release

```sh
VERSION=0.1.0 scripts/release-signed.sh
```

This builds for Apple silicon and Intel, signs, has Apple notarise it, and leaves `Lanyard-<version>.dmg` here. If the GitHub release for that version exists, it uploads the DMG there, with a second copy named `Lanyard.dmg` that the website links to. Create the release first, as a draft, so the website never points at a missing file. The one-time setup is at the top of the script.

## Icon

`scripts/make-icon.sh` draws it and packs `Resources/AppIcon.icns`. Change the drawing in `scripts/make-icon.swift`.

## Website

The page is in `site/`. It's plain files with no build step. Preview it with `python3 -m http.server -d site`. GitHub publishes it when `site/` changes on `main`.

## Licence

Lanyard is free and open source, under the [MIT licence](LICENSE).
