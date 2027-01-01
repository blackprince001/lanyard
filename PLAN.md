# Plan

One rule: the notch stays quiet, with only the badge tips showing, until something needs you, and hovering shows what's going on now.

## 1. Built

Next meeting, agents, jobs, timer, servers, music, battery.

## 2. More that needs you

- **Pull requests:** failed checks and review requests, through the `gh` command you're already signed in to.
- **Devices:** headphones connecting, and their battery.
- **Mic and camera:** see when they're on, and check yourself before a call.

## 3. Badges from other apps

The format is in [docs/PROTOCOL.md](docs/PROTOCOL.md).

Done: badge files, asking before a new source shows, `notch badge set`, `remove` and `check`, and three layouts to choose from.

1. Move Jobs onto the protocol, to prove it can carry a real badge.
2. Add `notch badge ask`.
3. Add an MCP server that uses the same commands.

## 4. Tools

Switches and sliders that run one command, so a small tool doesn't need its own app. The format, and what happens when something goes wrong, is in [docs/TOOLS.md](docs/TOOLS.md).

1. **Switch**, with Awake as the first real one. Done.
2. **Slider**, with the keyboard light as the first real one. Done.
3. **Button**, which runs once and says how it went. Needs a real tool that wants it.
4. **Readout**, which checks something every few minutes. Needs one too, and a limit on how long a check may take.
5. **A skill for agents**, once the format has stopped moving.

Holds for all of them: nothing runs until you've allowed that exact command, tools never get Lanyard's own permissions, and nothing outlives Lanyard.

## 5. Things to hold

- **Clipboard:** the last few copies. It must skip anything a password manager marks as private, and keep nothing on disk.
- **Hold:** park a file and drag it out later.
- **Shrink or convert:** images and PDFs.
- **Grab text:** drop a screenshot, copy its words.
- **Today:** the rest of the day's meetings and the one task you're on.

The grid holds six small badges in two rows. A third row makes nine, and the panel grows to fit. The drop features should still get their own panel that appears only while dragging, so they need no badges.

## Not doing

- Voice notes. They belong in EdgeNotes.
- Music through NPC (npc.aikins.xyz). It needs an account and publishes what you play. Worth another look if you want browser music, or a link to your profile.
