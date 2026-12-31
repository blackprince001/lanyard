# Tools, version 1

**Draft.** Details can change until Lanyard 1.0.

A tool is a switch in the notch that runs one command. Turn it on and Lanyard starts the command. Turn it off and Lanyard stops it.

Tools are not badges. [Badges](PROTOCOL.md) come from any program and never run anything. A tool runs only after you've seen its exact command and allowed it.

## A first tool

```json
{
  "lanyard": 1,
  "title": "Awake",
  "subtitle": "Keeps this Mac from sleeping",
  "icon": "cup.and.saucer.fill",
  "color": "teal",
  "switch": { "run": ["/usr/bin/caffeinate", "-i"] }
}
```

```sh
notch tool check awake.json   # says OK, or what's wrong
notch tool add awake.json     # puts it in the notch, where you allow it
notch tool list
notch tool remove awake
```

The file's name is the tool's id. Tools live in `~/Library/Application Support/Lanyard/tools`.

| Field | Needed | What it is |
|---|---|---|
| `lanyard` | yes | Always `1`. |
| `title` | yes | Up to 24 characters. |
| `subtitle` | no | Up to 60 characters. |
| `icon` | no | An SF Symbols name. |
| `color` | no | `blue`, `purple`, `orange`, `red`, `green`, `pink` or `teal`. |
| `switch.run` | yes | The program's full path, then its arguments. Up to 20 parts and 400 characters, so you can always read all of it. |

Lanyard refuses a file with a field it doesn't know. A badge can shrug that off, but in a tool the field might be the one that made it safe.

## How the command runs

- Directly, with no shell. `~`, `$HOME`, `*` and `|` mean nothing.
- In your home folder, with only `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG` and a plain `PATH`. Nothing else from Lanyard's environment is passed on.
- As itself. If it wants your calendar or files, macOS asks about that program. It can't use what you've allowed Lanyard.
- In the foreground. A command that puts itself in the background looks finished, so Lanyard turns the switch off and stops what's left in its process group.

## What can go wrong

| When | What happens |
|---|---|
| A new tool appears | It can't run until you allow it. |
| The tool's file changes | It turns off and asks again. |
| The program changes, or any file named in the command | It asks again the next time you turn it on. Updating a Homebrew program counts. |
| The program is missing or won't start | The switch stays off and says why. |
| The command quits by itself | The switch turns off, Lanyard drops down, and you see the last line it printed. |
| The command ignores being asked to stop | Lanyard forces it after 5 seconds. |
| The command started others | They're stopped with it, unless they left its process group. |
| You click twice | The second click does nothing until the first has finished. |
| Lanyard quits, crashes or is killed | The command stops. A small guard process holds it and notices Lanyard is gone. |
| Lanyard and the guard are both killed | The command carries on until Lanyard next opens, which stops it first. |
| Lanyard or the Mac restarts | Every switch starts off. |
| The file is broken | The tool shows what's wrong, and can't run. |
| You remove a tool | It stops, and its file goes to the Trash. |

## What it can't protect you from

- **A command you allowed.** Lanyard shows it and holds it to that. It can't tell whether it's a good idea.
- **Something already running as you.** It doesn't need Lanyard to run commands. It could also mark a tool as allowed, but gains nothing by it, since tools get none of Lanyard's permissions.
- **What a script loads.** Lanyard checks the files named in the command, not the ones they open.

## For agents that write tools

1. Write the file somewhere of your own and run `notch tool check`.
2. Run the command yourself first. Check that it stays running, stops on `SIGTERM`, and does its job.
3. Run `notch tool add`, and say what the command does in plain words.
4. Stop there. Allowing it is up to the person. Never write to Lanyard's settings to do it for them.
