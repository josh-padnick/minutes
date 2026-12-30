<p align="center">
  <img src="resources/AppIcon.png" width="160" alt="Minutes app icon: white and orange bars of a conversation on a green tile">
</p>

<h1 align="center">Minutes</h1>

A Mac app that records your Zoom, Google Meet and other calls, transcribes them on your Mac, and writes the notes. No bot joins the call. Written in [Blood](https://blood-lang.org/), with a small Swift helper for the Apple services that only Swift can reach.

## Run it

You need macOS 26 or newer on Apple silicon, Xcode's command line tools, and Blood 0.0.26 in `~/.blood`.

```sh
scripts/build-app.sh            # builds build/Minutes.app; the first time it gets FluidAudio from GitHub
scripts/build-app.sh --install  # and copies it to /Applications
```

The first recording makes macOS ask for the microphone (you) and system audio (everyone else). Allow both. Allow Screen recording too if you want video. Settings, under Permissions, shows what is allowed, asks for what is not, and opens the right page of System Settings when something was turned off. Run `scripts/make-cert.sh` once before building, and macOS will remember your answers between builds. The first time it signs, macOS asks for your password; choose Always Allow.

**Minutes > Check for Updates** compares your copy with GitHub, lists what changed, and gets and builds the new version from the folder you built it in. It also looks once a day; turn that off in Settings, under Updates.

## Who is talking

Your microphone is always you. For everyone else, Minutes watches who the call shows as talking and puts that name on the words. Set these up once in Settings, under Speaker names:

- **Zoom app:** allow Minutes under Accessibility. From macOS 27.3 that is called System & App Protection Override and macOS no longer asks: press +, pick Minutes under Recently Requested, click Choose Apps, and choose only Zoom. It reads names, mute state and the active speaker from Zoom's meeting window, never chat. Zoom must be in English. The window can be behind others but not minimized. If names are missing in Gallery view on a big call, switch to Speaker view.
- **Google Meet, and Zoom in Chrome:** press Set up. Minutes shows you a folder and opens Chrome's extensions page; turn on Developer mode and drag the folder in. The extension can only talk to Minutes on this Mac.

Wrong name? Fix it at the top of the transcript and it changes everywhere in that meeting's transcript.

## Upcoming calls

Upcoming lists the calls on your calendar for the next seven days and shows which ones Minutes will record. Each has its own switch; without a choice of yours, a call follows **Record every call**. Recording starts when you join, as long as Minutes is open, and the recording takes the meeting's name.

Minutes reads the calendars on this Mac through macOS, so there is no separate sign-in and nothing is sent anywhere. For Google Calendar, add your Google account in System Settings, under Internet Accounts, and turn on Calendars. Meetings count as calls when they have a Zoom, Google Meet or Teams link. All-day events and ones you declined are left out. Press Calendars on the same screen to see every calendar Minutes looks at and switch off any that aren't yours, such as a family member's.

When nothing says who is talking, Minutes goes by voice. After the meeting it listens on this Mac, labels each person Speaker 1, Speaker 2 and so on, and you name them at the top of the transcript; the button beside each plays them. Give two the same name if one person came out twice. It downloads a 22 MB model the first time. Quick overlapping replies are the hardest to place. If you turn on Remember voices in Settings, it recognizes people you named before; their voice patterns stay on this Mac.

## In-person meetings

Press the button with people on it, beside Record. Minutes records the room through this Mac's microphone and tells everyone apart by voice; press Me beside your own.

## Zoom cloud recordings

For meetings you host on a paid Zoom plan, Zoom can do the recording and Minutes fetches the transcript with everyone's names. If Minutes recorded the same call, it takes just the names.

1. In Zoom's web settings, turn on cloud recording and its audio transcript. Turn on automatic recording there too if you never want to press Record.
2. At [marketplace.zoom.us](https://marketplace.zoom.us), choose Develop, then Build App, then Server-to-Server OAuth App.
3. Under Scopes, add the ones for viewing a user's cloud recordings (they start with `cloud_recording:read`). Activate the app.
4. Paste its Account ID, Client ID and Client Secret into Minutes, in Settings, under Zoom cloud. They are kept in your keychain.

Minutes checks every ten minutes while it is open. Only recordings from the day you connect onward are fetched.

## Sending a notetaker

For a meeting you can't attend, press the button beside Record and paste the link. A separate Chrome window opens, signed in to nothing, with its microphone and camera blocked and its name filled in. You press Join; the host lets it in. Minutes then records what it hears and leaves when the meeting ends. It does not try to pass as a person or get past a check that asks for one, so some meetings will refuse it.

## Who writes the notes

Speech is always transcribed on this Mac by Apple's speech model, and audio never leaves it. You choose what reads the transcript:

| Engine | What it uses | Transcript goes to |
|---|---|---|
| Claude | Your Claude subscription, through the `claude` command | Anthropic |
| ChatGPT | Your ChatGPT subscription, through the `codex` command | OpenAI |
| Apple on-device | The model built into macOS | Nowhere |
| Local server | Ollama, LM Studio or anything with an OpenAI-style API | The address you enter |

There are no API keys. Minutes removes `ANTHROPIC_API_KEY` and `OPENAI_API_KEY` before it runs the first two, so they cannot bill per token by accident. Both run without tools.

## What it does

- Notices when Zoom, Meet, Teams, Slack or FaceTime starts using the microphone and offers to record, or records by itself if you turn that on
- Video of the meeting window, played beside the notes in step with the sound. Only that window is filmed, and in a browser only while the call's tab is in front; turn it off in Settings, under Recording
- Live transcript, running notes, highlights and typed notes during the call
- Afterwards: summary, key points, action items, decisions, an outline by chapter, and seven layouts such as sales call and 1:1
- A dictionary in Settings for names and jargon: the transcriber expects them, what it mishears is put right, and the notes use your spelling
- Every point is a click away from the moment it was said, in the recording and the transcript; playback at up to 2×; highlights save as audio clips
- Insights: who talked, longest stretch, wait before replying, questions, pace, and where your topics came up
- Ask one meeting or all of them; search everything said
- Copy or save as Markdown

Shortcuts: ⌘R record, ⇧⌘H highlight, ⌘K ask, ⌘1 to ⌘5 tabs, ⌘P play, space to pause and resume, ← and → skip 15 seconds, ⌘, settings.

## How it fits together

```
src/      the app, in Blood: state and behavior in app.blood, views in *view.blood
helper/   Swift: capture, video, speech, on-device model, playback, speaker names, the guest, Zoom's API
helper/voices/   Swift: telling voices apart, a program of its own
native/   Objective-C: the video player inside the window, which follows the sound, and the Minutes menu
resources/extension/   the Chrome extension; the guest's window runs the same names.js
dev/      tools that render screens and run the notes pipeline without a window
```

The app and helper talk through files in the meeting's folder. The helper appends what it hears to `events.jsonl` and raw audio to `audio.pcm`, so if either program dies mid-call, the next launch rebuilds the meeting. Everything is under `~/Library/Application Support/Minutes`.

Without headphones the microphone also hears the other side. `src/echo.blood` drops those repeats by comparing what both channels said at the same time.

## Check it

```sh
scripts/test.sh
```

To see a whole meeting without recording one, make the sample: ten minutes of invented conversation with sound, video, a transcript and notes.

```sh
dev/sample/make.sh /tmp/minutes-sample
MINUTES_HOME=/tmp/minutes-sample build/Minutes.app/Contents/MacOS/minutes
```

To look at a screen without opening a window:

```sh
blood build minutes.gallery.main -o build/gallery
MINUTES_HOME=/path/to/demo MINUTES_HELPER=build/minutes-helper MINUTES_SHOW=insights build/gallery --headless-render out.png --frames 4
```

## Limits

- Speaker names depend on how Zoom and Meet draw their windows, so an update on their side can stop them. Recording and transcripts carry on without them.
- On a call, two people sharing one microphone or room get one name, unless nobody has one and Minutes goes by voice.
- Video starts once an app in the call has used your microphone, so a webinar you only listen to has none.
- System audio includes anything else your Mac plays during the call.
- Blood is an early release with breaking changes, so `package.blood` pins the version.

## Credits

Voices are told apart with [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0) and its [Core ML conversions](https://huggingface.co/FluidInference/speaker-diarization-coreml) of [pyannote community-1](https://huggingface.co/pyannote/speaker-diarization-community-1), with the WeSpeaker embedding model and VBx clustering by BUT Speech@FIT. The models are modified from the originals by that conversion and are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). License texts are in the app, under Contents/Resources/Licenses.
