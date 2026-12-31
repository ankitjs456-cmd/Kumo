# Setting up the job tracker

Make a Notion table called exactly **Job Tracker** with these columns.

| Column | Type | Notes |
|---|---|---|
| Company | Title | |
| Role | Text | |
| Status | Select | Saved, Applied, Interview, Offer, Closed |
| Type | Select | Consulting, Marketing, Sales, Business development, Finance, Startup, Retail, Other |
| Link | URL | |
| Applied on | Date | |
| Contact | Text | |
| Next step | Text | What Kumo reads out |
| Next step date | Date | When she brings it. A date with no time means 10am |
| Got a reply | Checkbox | |
| Follow-ups | Number | |
| Last touch | Date | |
| Today | Select | 1, 2, 3 |
| Today set on | Date | |
| Notes | Text | |

## Connect Kumo

1. In Notion's developer portal, make an internal connection called Kumo and give it access to Job Tracker.
2. Click the paw in your menu bar, then **Connect Notion…**, and paste the access token there.

Never put the token in this repo.

## The morning three

If a row has a number in **Today** and today's date in **Today set on**, Kumo reads those rows out once in the morning. You can fill them in by hand. I have a scheduled Claude task do it at 7:44: it picks up to three rows, interviews and offers first, then anyone who replied, then the most overdue.

## The page

`tracker-page` is built to run as a Claude artifact, because it reaches Notion through your Claude connection. Build it with your own table:

```
python3 tracker-page/build.py DATA_SOURCE_ID TABLE_LINK
```

Then ask Claude to make an artifact from `tracker-page/index.html` with access to your Notion connector.
