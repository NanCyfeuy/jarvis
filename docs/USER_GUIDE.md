# JARVIS user guide

JARVIS is a personal assistant for Android. It keeps tasks, reminders, habits, classes, notes and money in one place. You can do everything by hand, or ask the assistant once you connect an AI service.

[Bahasa Indonesia](PANDUAN.md)

## Contents

1. [Install and update](#1-install-and-update)
2. [First start](#2-first-start)
3. [Connect an AI service](#3-connect-an-ai-service)
4. [Home](#4-home)
5. [Plan](#5-plan)
6. [Calendar](#6-calendar)
7. [Habits and workouts](#7-habits-and-workouts)
8. [Study](#8-study)
9. [Notes](#9-notes)
10. [Money](#10-money)
11. [The assistant](#11-the-assistant)
12. [Share to JARVIS](#12-share-to-jarvis)
13. [Widgets and quick voice](#13-widgets-and-quick-voice)
14. [Look and lock](#14-look-and-lock)
15. [Backup and restore](#15-backup-and-restore)
16. [Privacy](#16-privacy)
17. [Common problems](#17-common-problems)

The bottom menu has **Home**, **Plan**, **JARVIS** (the chat), **Habits** and **Money**. The two icons at the top of Home open **All features** and **Settings**. If you rename the assistant, its name replaces "JARVIS" in the app.

## 1. Install and update

JARVIS needs Android 7.0 or later on a 64-bit ARM phone.

### Install

1. Download the APK from the [latest release](https://github.com/NanCyfeuy/jarvis/releases/latest).
2. Open the file. If Android asks, allow installing from that source.

### Update

1. Make a [backup](#15-backup-and-restore) first.
2. Download the new APK and install it **over** the old one. Your data stays.
3. Never uninstall JARVIS without a backup. Uninstalling deletes the data on the phone.

## 2. First start

### Keep everything on this phone

1. On the first screen, stay with **Use this phone**.
2. Fill **Your name (optional)** and **Name of your assistant (optional)** if you like. Both may stay empty.
3. Press **Start**. No account or server is needed.

If you have a backup from another phone, press **Restore a backup** on the first screen.

### Use your own server

1. Press **Connect to a server**. This is only for a JARVIS server that you run yourself.
2. Enter the **Server URL** and press **Check**.
3. Sign in, or create the owner account on a new server.

## 3. Connect an AI service

1. Open **Settings**, then **AI model**.
2. Choose a service: Google (Gemini, also free of charge), OpenAI, Anthropic or OpenRouter. For your own Ollama or another service, choose **Another service**.
3. Make a key on the website of the service and copy it.
4. Paste it under **API key** and press **Check and save**.

The chat, voice requests, reading photos and receipts, summarizing a note and making flash cards from a note need an AI service. Tasks, reminders, habits, workouts, classes, grades, flash cards, notes and money work without one.

## 4. Home

Home shows your day: the schedule, nearest tasks, to-dos, workout, habits and spending. A ring shows how much of the day is done. Pull the page down to refresh.

### Choose a layout

1. Open **Settings**, then **Home page**. A long press on the title **Home** opens it too.
2. Under **Layout**, choose **List**, **Tiles** or **Day line**. Day line puts everything in the order of the clock, without spending and the week review.

### Arrange sections and movement

1. In the List or Tiles layout, drag a section by its grip to move it.
2. Use its switch to show or hide it.
3. Under **Motion**, choose **Full**, **Little** or **Off**.

## 5. Plan

### Add a task

1. Open **Plan**, tab **Tasks**.
2. Press **+**.
3. Write the task. Add a deadline, category, priority or reminder if you need them.
4. Press **Save**.

### Break a task into steps

1. Open the task.
2. Press **Add a step** and write it. Repeat for each step.

### Write a to-do

1. Open **Plan**, tab **To-do**.
2. Type in **Write a to-do**. Small things for today are kept apart from **Someday**.
3. Touch the circle when it is done.

### Set a reminder

1. Open **Plan**, tab **Reminders**.
2. Press **+**.
3. Write the **Title** and choose **When**.
4. Choose **Repeat** if it comes back, then press **Save**.

The notification has **Done** and **Snooze 10 min**.

## 6. Calendar

Open it from **All features**, then **Schedule**, or with **Calendar** on Home. Switch between **Month** and **7 days**.

### Add an activity

1. Press **+**, then **Activity**.
2. Enter the **Name** and **Date**, and a time or **All day**.
3. Add a place, note, reminder or repetition if you like.
4. Press **Save**. This works without internet.

### Connect the calendar of this phone

This brings your activities into Google Calendar without a Google sign-in in JARVIS.

1. Open **Settings**, then **Connected apps**.
2. At Google Calendar, press **Calendar of this phone**.
3. Allow the calendar permission and choose a calendar.
4. If the page offers **Allow the account**, press it so that changes arrive sooner.

Activities are written to that calendar, changes made there come back, and the calendar page also shows its other events.

### Connect with Google sign-in

This needs a Google OAuth client of your own.

1. In **Connected apps**, press **Set up Google** and enter the client ID and secret, following the text on that screen.
2. Press **Connect** and sign in.

**Use a calendar link** instead reads a calendar by its iCal address, but cannot change it.

## 7. Habits and workouts

### Add a habit

1. Open **Habits** and press **+**.
2. Enter the **Name** and choose an **Icon** and **Color**. **All symbols** opens the whole list with a search; **Your own** mixes a color.
3. Choose the **Days** and, if you like, a **Reminder**.
4. Switch **Used in JARVIS chat** off if the AI must not receive this habit. Habits that are still hidden can be allowed together with **Allow** below the list.
5. Press **Save**. Mark it each day with its circle.

### Record a workout

1. Open **Habits**, tab **Workouts**.
2. At the start, press **See an example plan** and **Use this plan**, or **Make my own**.
3. Press **Start training** and mark each set you did. After a set, the rest counts down.
4. For an exercise in seconds, such as a plank, touch an open set to run its timer. Hold it to mark it without the timer.
5. Press **Save training**. A summary appears: duration, sets, records and how each exercise differs from the time before. In the history, the chart icon opens it.

**Load** is chosen on the edit page of an exercise: **Body weight** (no kg), **Weight** or **Added weight**. Touch the number under a set mark, such as 10 × 40 kg, to change the repetitions or seconds and the kg of that set; **Same for the sets after this** copies them on. The kg buttons go 2.5 kg (hold for 0.5 kg), or type the number. Classic has one kg control for all sets. A set that beats your best gets a trophy.

Equipment taken? Choose **Swap for today** in the menu of the exercise; the workout itself stays as it is. Classic has no such menu.

**Warm-up** and **Cool-down** are set in the form of the workout; **Add warm-up and cool-down** fills in ready lists for the muscles it trains. While training, press **Start** on their line: all moves run one after another with 5 seconds between them, with **Pause**, **Next** and **Stop**. The line can also be ticked by hand or skipped. Neither counts as sets.

The timer goes on while you are on other pages. A small bar at the bottom shows its time; touch it to go back to the training. Leaving the training page keeps what you entered: find it under **Continue**. To throw it away, press **Discard**.

The timer icon on the training page opens its settings: four **Layouts** (List, Full screen, Active card and Classic), the length of the rest, vibration, sound and the 3-2-1 count. Its **Sound** row chooses the sound of the timer, the group **Training timer** of Notification sounds. Classic has one mark for each exercise and no rest. Each exercise can have a rest of its own on its edit page.

### Health, journal and achievements

All of these are in **All features**.

- **Health**: write down sleep, water and weight.
- **Journal**: write about your day and choose its mood.
- **Your week** and **Statistics**: look back at the week and compare your days. Statistics are counted without AI.
- **Achievements**: points, badges, and goals of your own with **Add a goal**.
- **Search**: finds things from the whole app.

## 8. Study

These pages are in **All features**. One switch there can hide all academic features.

### Enter your classes

1. Open **Classes** and press **Start with a semester**.
2. Enter its name, first day and last day, then **Save**.
3. Press **New class**, choose the **Course**, days and times, then **Save**.

### Keep grades

1. Open **Grades** and press **Add grades**.
2. Choose **A course**, or **An earlier semester, only its average**.
3. Press **Set a target** to set a GPA target. **Simulation** shows the scores you still need.

### Study with flash cards

1. Open **Flash cards** and press **New deck**.
2. Open the deck and press **New card**. Enter the question and answer.
3. When cards are due, start a review, press **Show the answer**, then **Forgot**, **Hard**, **Good** or **Easy**.

### Focus

1. Open **Focus**. Choose a task or category if you like.
2. Press **Start to focus**. **Pause** and **Finish** control the session.
3. **Study time** shows your totals.

## 9. Notes

### Write a note

1. Open **All features**, then **Notes**, and press **New note**.
2. Write a title and text. Use the buttons for a heading, list item, line to tick, photo, bold, italic or strikethrough.
3. Typing `- ` or `1. ` starts a list.

### Move lines and photos

1. Drag a line, heading or photo by its grip to move it.
2. Drag the mark of a list line sideways to indent or outdent it.

### Sort your notes

1. In a note, open **More** for **Colour**, **Archive** or the place of ticked lines.
2. In the list, long press to select several notes.
3. Open **Archive** to see archived notes.

## 10. Money

### Add wallets and transactions

1. Open **Money**, tab **Wallets**, and press **Add wallet**.
2. Press **+** to add a transaction.
3. Choose **Expense**, **Income** or **Transfer**.
4. Enter the amount, description, wallet and category, then **Save**.

**Summary**, **Transactions** and **Charts** show where the money went. The eye icon hides amounts.

### Budgets, savings goals and recurring entries

1. Press **More** (three dots) on Money.
2. Choose **Budgets**, then **Add budget**.
3. Choose **Savings goals**, then **Add savings goal**. A goal tracks progress only; wallet balances do not change.
4. Choose **Recurring** for rent, salary and other entries that come back.

### Debts and split bills

1. Open **All features**, then **Debts**.
2. Press **Add**, choose **I lent money** or **I borrowed**, fill in who and how much, then **Save**.
3. Open a debt to record what was paid back.
4. For a shared cost, press **Split a bill**, add the people and choose **Equal parts** or **Own amounts**.

### Subscriptions

1. Open **All features**, then **Subscriptions**.
2. Press **Add a subscription**.
3. Enter the name, amount, how often, next date and reminder.
4. When it is due, mark it **Paid** or **Skip** it.

### Export to CSV

1. In Money, press **More**, then **Export CSV**.
2. Choose the period and wallet, then export and save or share the file.

## 11. The assistant

### Chat by text, voice or photo

1. Open **JARVIS** in the bottom menu.
2. Type and press the send button, or use the microphone and speak.
3. To ask about pictures, press **Add a photo** (up to five), then send.

A long press on your message lets you copy it or **Edit and send again**.

### Spoken replies

1. Open **Settings**, then **Spoken replies**.
2. Choose when replies are read, the voice, the speed and the language you speak.

### Approve, undo and set autonomy

1. Read the card of an action. Press **Approve**, **Edit** or **Reject** when it asks.
2. For an action already done, **Undo** takes it back where offered.
3. In **Settings**, then **Permissions**, a switch that is on means that JARVIS asks first. What is switched off is done at once and can be undone in the chat. Deleting always asks.

### Memory

1. Open **Settings**, then **Memory**.
2. Read, add, change or delete what the assistant remembers.
3. Switch off **Use in the chat** to keep a memory without using it.

### Summary of the day and routines

Open **Settings**, then **Summary and routines**. It has the summary of today, **Scan Receipt**, and **New Routine** for what JARVIS does at regular times.

## 12. Share to JARVIS

### Share text, links or pictures

1. In another app, press Share and choose **JARVIS**.
2. Choose **Ask JARVIS**, **Save as a note**, or, for text, **Make it a task or to-do**.

Up to five pictures are taken. Nothing is stored or sent before you choose.

### Record a receipt or payment screenshot

This needs an AI service.

1. Share **one** picture to JARVIS.
2. Choose **Record money from it**.
3. **Check the amount and the direction** (expense or income) before you save.
4. Choose the wallet and category, then **Save**. A warning appears if a similar entry exists on that day.

## 13. Widgets and quick voice

### Add a widget

1. Open the widget list of your home screen and find JARVIS.
2. Choose **Today**, **Next class** or **To-do**.

### Talk from outside the app

1. Open **Settings**, then **Quick voice**.
2. Press **Add to home screen** or **Add to quick settings**.
3. Touch it and speak. A small panel opens over the app you are in.

## 14. Look and lock

### Change the look

In **Settings**:

1. **Appearance**: like the phone, light or dark.
2. **Colour**: choose a main colour, or **Your own**.
3. **Language**: Indonesian, English or like the phone.
4. **Display size**: make everything smaller or larger.

### Lock the app

1. Open **Settings**, then **App lock**.
2. Switch on **Lock JARVIS**.
3. Under **Opens with**, choose **Lock of the phone** or **PIN of the app**.
4. Choose **Locks again after**.

## 15. Backup and restore

These apply when your data is on this phone.

### Make a backup

1. Open **Settings**, then **Backup**, then **Back up data**.
2. Set a password of at least 8 characters. A forgotten password cannot be recovered.
3. Press **Save Backup** or **Share Instead**.
4. Keep a copy outside the phone, for example with **Send a copy**.

Under **Back up automatically** you can choose a folder and how often. Automatic backups are made when you open JARVIS, and they stay on the phone until you send a copy.

### Restore

1. Open **Settings**, **Backup**, **Restore a backup** (or use it on the first screen).
2. Choose the file and enter its password.
3. The file **replaces everything** in JARVIS on this phone.

## 16. Privacy

- With **Use this phone**, your data is stored on the phone.
- A question to the assistant goes to your AI provider with the data needed for the answer, including photos you send. With your own Ollama it stays on your machine.
- The text of your journal is sent only when you speak about the journal.
- Speech is turned into text by the speech service of your phone, which may use the internet.
- Connected apps (Google, Notion) exchange data with those services.
- API keys are stored encrypted, and the app shows only their last characters.

## 17. Common problems

### A reminder does not ring

1. Open **All features**, then **Reminders**.
2. If it says **Notifications are off** or **Exact alarms are off**, press **Allow**.
3. If it says something is not set, press **Set again**.
4. Check **Settings**, **Notification sounds**, and the volume and Do Not Disturb of the phone.

### The AI does not answer

1. Check the internet connection.
2. Open **Settings**, **AI model**, and press **Test the connection**.
3. If it fails, use **Replace the key** or choose another model. A busy service or a used-up quota may need a wait.

### The app starts slowly after an update

1. Wait while it shows **Starting JARVIS...**. The first start after an update takes longer.
2. If it says **JARVIS did not start**, press **Restart**. **Copy details** copies the error.

### Voice does not work

1. Allow the microphone for JARVIS in the settings of the phone.
2. Check the internet; the speech service of the phone may need it.
3. In **Settings**, **Spoken replies**, check the language you speak.

### A widget is empty

Open JARVIS once. The widget is filled from the app.
