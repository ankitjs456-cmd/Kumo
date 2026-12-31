# Kumo

**A pixel art fox who lives on your Mac and brings you your reminders on a little sled.**

![Kumo with a reminder on her sled](docs/images/reminder.png)

I'm Ankit. I don't come from a coding background. I designed and directed this app, and built it with Claude, Anthropic's AI assistant, over three days in December 2026.

This page is in two halves. The first is for anyone, no technical knowledge needed. The second is for people who want to run it or read the code.

## The short version

**The problem.** Most reminders are a small box in the corner of the screen. You swipe it away and forget it.

**The idea.** Make the reminder a character. Kumo walks off your screen, comes back dragging a sled with your reminder on it, and waits until you deal with it.

**What it became.** A working Mac app that takes reminders in plain English, runs focus sessions, tells you when to stretch and can keep track of job applications.

## What it does

- **Plain English.** Type "call mom at 5pm" and she brings it at 5pm.
- **Repeats.** "Send 3 applications every weekday at 10am" comes back every weekday.
- **Links.** Paste one into a reminder and it gets an Open button.
- **One shortcut.** Add a reminder from any app in seconds.
- **Focus time.** "Focus 45 min on my essay" hides her until time's up.
- **Stretch walks.** She crosses the screen with a sign when you've sat too long.
- **Celebrations.** She's happy when you finish something, and proud when the day is clear.

| Adding a reminder from any app | Time to stretch |
|---|---|
| ![The quick add box](docs/images/quick-add.png) | ![Kumo carrying a stretch sign](docs/images/stretch.png) |

| After a good pat | When everything is done |
|---|---|
| ![Kumo on her back with hearts](docs/images/pat.png) | ![Kumo saying she is proud](docs/images/proud.png) |

## The job application tracker

This part grew out of the reminders. Applying is only half the work. The follow-up is easy to forget.

1. You type "applied to Acme for Analyst".
2. The application goes into a table in Notion, a popular notes and planning tool.
3. A few days later Kumo brings you "Follow up with Acme".
4. You click Done and the table updates itself. She plans one more nudge a week later, then lets it rest.

There's also a page that shows every application as a card, from saved to offer, and which kinds of role reply most.

## What I did and what the AI did

**My part**

- Chose the character and refined her over several rounds: colour, tails, ears, what she wears.
- Decided what went in, what changed and what was dropped. I listened to seven versions of her sound before settling on a soft woof.
- Took it from a fun desktop pet to something useful every day, with repeating reminders, focus blocks and the tracker.
- Asked to talk through the tracker before any of it was built, then picked the approach.
- Ran the first version on my Mac and reported the errors that stopped it building.
- Reviewed the code along the way.

**Claude's part**

- Wrote the code and the tests.
- Drew the pixel art from my directions.
- Suggested options and explained the trade-offs, so I could choose.

The full story, including what went wrong, is in [How I made Kumo](docs/how-i-made-kumo.md).

## What I learned

- **Small steps win.** Each feature was added and checked before the next one.
- **Decide before you build.** Talking the tracker through first meant building it once.

## Does it work?

The app has a test version that runs itself, clicks through its own features and reports what passed. The last full run on my Mac passed all 84 checks. A separate set of 78 example sentences checks that she reads times and dates correctly.

Being straight about the limits: it runs only on Macs with an Apple chip, and the Notion connection was tested against a simulated Notion.

**The one thing I'd take to any project: being clear is most of the work.** "Make it nicer" goes nowhere. "Six tails, black ears, no scarf" gets you there.

---

# For technical readers

## Install

You need a Mac with an Apple chip and macOS 12 or newer.

1. Download this repo and open the folder.
2. Open Terminal, type `bash` and a space, drag **Build Kumo.command** into the window and press Return. If your Mac asks for Apple's free Command Line Tools, install them and do it again.
3. Kumo lands in the Applications folder inside your home folder and opens herself. Look for the paw in your menu bar.

## How it's built

| Where | What |
|---|---|
| `src/Kumo.swift` | The whole Mac app, in Swift and AppKit |
| `src/parser.js` | Turns a sentence into a reminder. Plain JavaScript, run by macOS's own JavaScriptCore |
| `art/` | Every pose, as sprite strips |
| `tools/` | The Python that draws the art, pixel by pixel |
| `tests/` | The sentence tests, and the test build that checks the app |
| `tracker-page/` | The visual job tracker |
| `docs/how-i-made-kumo.md` | The story of how it was made |
| `docs/job-tracker.md` | How to set up the tracker with your own Notion table |

A few choices worth knowing:

- **The sentence reader is separate from the app**, so it can be tested in a second without a Mac.
- **She never takes your keyboard.** Her windows can't become active, so you can keep typing while she walks past.
- **Offline is fine.** Tracker changes wait in a queue and are sent when you're back online.
- **Light on the machine.** She uses under 1% of the processor while sitting still.

## Tests

Run `node tests/parser.test.js` for the sentences. Run `bash "tests/Test Kumo.command"` for the whole app. It uses its own data, so yours is safe.

## Privacy

Everything stays on your Mac. No account and no tracking. She goes online only if you connect Notion, and that key is kept in your Mac's Keychain.

## Credits

The starting idea came from Aevy TV's "Turn Your Pet Into a Desktop Buddy" guide. Kumo's design is original.
