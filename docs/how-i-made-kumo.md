# How I made Kumo

I don't come from a coding background. This is how a pixel fox went from an idea to a working Mac app in three days, including the parts that went wrong.

I worked with Claude the whole way. I said what I wanted, looked at what came back and said what to change. Claude wrote the code and drew the art.

## 1. Start with an idea

I found a guide by Aevy TV on turning a pet into a desktop buddy. My first picture looked too much like a character that already exists, so I dropped it and went for something original: a cute fox with lots of tails.

## 2. Get the look right first

The first fox was plum with mint tail tips. It wasn't her. So I kept going, one change at a time:

- "It should be a bright orange, or red-orange."
- "The orange should be on the full tail."
- "Remove the plus sign from the forehead."
- "Make it six tails, with black ears."
- "Don't keep the scarf."

Only then did we draw the other poses. Every pose copies the first one, so fixing the look early saved doing everything twice.

## 3. Build it, and watch it fail

I double-clicked the first build and it broke with two errors. I pasted the whole message back. One was a name that clashed with one of Apple's. The other was how the app started up. Both were fixed the same day.

After that Claude made a test copy that runs itself and reports what passed. It caught things I might have missed. After you closed the menu panel, your typing didn't go back to the app you were in. That would have been annoying every single day.

## 4. Add one thing at a time

First the sled, then stretch walks, then the focus timer, patting and the proud moment. Each new version ran through the checks before it went on my Mac.

## 5. Get the small things right

Her sound took seven tries: two yips, a low woof, three chirps, a bell, a purr and two versions of "kon kon", which is how a fox sounds in Japanese. I liked the idea of that last one, but it didn't sound good. We went back to the woof and played it twice.

## 6. Make it useful

At this point she was fun. I asked what would make her more productive for me. Out of that came:

- reminders that repeat
- links that open from the note
- one shortcut that works in any app
- automatic follow-ups when I apply for a job

## 7. Think before building the big part

I wanted job applications tracked in Notion. Before anything was built, I asked to brainstorm it first. We compared ways to connect everything and settled on a simple split:

> Notion holds everything. Claude does the thinking. Kumo does the nagging.

I also wanted it to look good enough to open every day, so the tracker page has its own pixel winter scene. The sky changes with the time of day.

## What I'd tell someone starting today

- **Lock the look first.** Everything else copies it.
- **Ask for one change at a time.** You can see what each one did.
- **Paste the whole error.** Don't summarise it.
- **Plan the big parts before you build them.**
- **Say no.** Some of the best decisions were things I took out.

## Still to do

- Prove the Notion link over time with real applications. So far it has passed its tests against a simulated Notion.
- Get it running on older Macs with Intel chips.

**Being clear is most of the work.** The code came from Claude. Knowing what to ask for had to come from me.
