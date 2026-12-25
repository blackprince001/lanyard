# Badge protocol, version 1

**Draft.** Lanyard reads these badges today, except for questions, which are marked below. Details can still change until Lanyard 1.0.

Any program on your Mac can hang a badge in Lanyard. It writes a small JSON file, and Lanyard draws it. There's no server, no account and no library to install.

## A first badge

```sh
notch badge set deploy --from fly --title "Deploying" --subtitle "Step 3 of 5" --progress 0.6
notch badge remove deploy --from fly
```

The command checks the badge and writes the file. Programs can also write it themselves.

Run `notch badge --help` for the other options.

## Where files go

```
~/Library/Application Support/Lanyard/badges/<source>/<id>.json
```

`source` is your program and `id` is the badge. Both use lowercase letters, digits and hyphens, up to 40 characters. Write to a temporary file in the same folder, then rename it, so Lanyard never reads half a badge. Writing the same `id` again replaces the badge. Deleting the file removes it.

## A badge

```json
{
  "lanyard": 1,
  "title": "Deploying",
  "subtitle": "Step 3 of 5",
  "icon": "shippingbox.fill",
  "color": "blue",
  "state": "active",
  "body": { "type": "progress", "value": 0.6 },
  "actions": [{ "type": "link", "label": "Open logs", "url": "https://fly.io/apps/shop" }],
  "expires": "2026-12-25T18:00:00Z"
}
```

| Field | Needed | What it is |
|---|---|---|
| `lanyard` | yes | Protocol version. Always `1`. |
| `title` | yes | Up to 24 characters. |
| `subtitle` | no | Up to 60 characters. |
| `icon` | no | An SF Symbols name. An unknown name shows a plain badge icon. |
| `color` | no | `blue`, `purple`, `orange`, `red`, `green`, `pink` or `teal`. Lanyard picks the shade for light and dark. |
| `state` | no | See below. Default `quiet`. |
| `body` | no | What the open badge shows. Default is the title and subtitle. |
| `actions` | no | Up to three buttons. |
| `terminal` | no | Written by `notch badge set`, for the `terminal` button. |
| `expires` | no | When Lanyard removes the badge. Default is an hour after the file was written, and a day at most. |

### States

| State | Means | What Lanyard does |
|---|---|---|
| `quiet` | Nice to know | Shows it in the panel |
| `active` | Working on something | The tip hangs lower |
| `needs-you` | Can't go on without you | Drops down, and stays beside the notch |
| `done` | Finished well | Drops down once |
| `failed` | Finished badly | Drops down once |

### Bodies

- `{ "type": "progress", "value": 0.6 }`, from 0 to 1.
- `{ "type": "number", "value": "24°", "caption": "Accra, clear" }`
- `{ "type": "list", "rows": [{ "title": "...", "subtitle": "..." }] }`, up to 10 rows.

If Lanyard doesn't know a body type, it shows the title and subtitle, so always fill those in.

### Actions

- `link` opens an `https` address, or `http` on `localhost`. Lanyard shows the site's name under the button.
- `terminal` goes to the terminal that made the badge. `notch badge set` records which one that is.
- `answer` will send a choice back. It isn't built yet, so Lanyard ignores it.

No action can run a command, and none will be added that does.

## Asking a question

Not built yet. This is the plan.

```sh
notch badge ask ship --from codex --title "Ship it?" --answer yes="Yes" --answer no="Not yet"
```

This will show a `needs-you` badge, wait, and print the `id` of the button you pressed. It will exit with 0 for an answer, 2 if the badge expired, and 3 if you dismissed it.

Treat no answer as no. Any program running as you could also write an answer, so don't use one as the only approval for something you can't undo.

## Permission

The first time a source shows up, Lanyard asks whether to allow it, and shows nothing from it until you do. You can mute, block or forget a source at any time.

This keeps out clutter. It doesn't prove who wrote a file, because any program running as you can write to the folder under any name. That's why a badge can only show text and open links.

## Limits

- 16 KB a file, 20 badges a source and 30 sources. Lanyard ignores the rest.
- Lanyard redraws a badge at most once a second.
- A source can drop down once a minute. After that, its badges change quietly.
- Don't put secrets in a badge. The file is readable by any program running as you.

## When something's wrong

`notch badge set` refuses a bad badge with exit code 64 and says why:

```json
{ "error": { "code": "TOO_LONG", "field": "title", "message": "title is 31 characters. The most is 24." } }
```

For files written directly, `notch badge check FILE` gives the same answer. Lanyard skips a bad file and leaves the others alone. It is less strict than `check`: a colour, state, icon or body it doesn't know falls back to the default, so badges written for a newer Lanyard still show.

## Changes to the protocol

New fields, bodies and colours can be added within version 1. Lanyard ignores fields it doesn't know, so older apps keep working. Removing a field or changing what one means needs version 2, and Lanyard will keep reading version 1.

## Still to decide

- Whether a `needs-you` badge should make a sound.
- Whether sources can bring their own icon.
- How a badge works from another computer, such as a build server. Version 1 is this Mac only.
