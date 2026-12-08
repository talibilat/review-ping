# ReviewPing

ReviewPing lives in the Mac menu bar. Every 30 minutes it looks on GitHub for your open pull requests that are waiting for approval. It opens your Teams chat in the Teams app and pastes each new PR's title and link into the message box. It never presses Send. You read the message and send it yourself.

If you don't send right away, new PRs are added below the ones already in the message box. PRs keep adding up in one message until you send it.

## Screenshots

The people, repositories and tickets below are made up.

| Main | PR Check |
| --- | --- |
| <img src="docs/screenshots/main.png" width="360" alt="Main tab: Ready to merge and Waiting for approval"> | <img src="docs/screenshots/pr-check.png" width="360" alt="PR Check tab: other people's open PRs and who reviewed them"> |
| Your open PRs. Approved ones sit under **Ready to merge**. The dot before a title is blue until the PR is in the Teams message, then yellow. | Other people's open PRs, who reviewed each one, and **Review all**. |

| Leaderboard | Trend |
| --- | --- |
| <img src="docs/screenshots/leaderboard.png" width="360" alt="Leaderboard tab: podium and ranking"> | <img src="docs/screenshots/trend.png" width="360" alt="Leaderboard trend chart: running total per person"> |
| Who opened the most PRs in the last 24 hours, week or month. | The chart button shows each person's running total as a line. |

| Settings |
| --- |
| <img src="docs/screenshots/settings.png" width="360" alt="Settings page"> |
| GitHub accounts, the Teams chat, how often to check, and notifications. |

To take them again, run `scripts/screenshots.sh`. It opens each screen in demo mode, with made-up data, and saves a picture of only the ReviewPing window in `docs/screenshots`. Demo mode never asks GitHub, never pastes into Teams and never changes your PR list or settings.

## What you need

- A Mac with macOS 14 or later and the Microsoft Teams desktop app, signed in.
- The GitHub command line tool. Install it with `brew install gh`, then run `gh auth login`. ReviewPing reads your PRs through it, so it has no sign-in of its own.
- Accessibility access for ReviewPing. macOS asks for it the first time ReviewPing pastes. ReviewPing uses it to click the Teams message box and paste.

No Teams admin approval is needed. ReviewPing works the way you would: open the chat, click the box, paste.

## Install

[Download ReviewPing.dmg](https://github.com/talibilat/review-ping/releases/latest/download/ReviewPing.dmg) from GitHub. It's for Apple silicon Macs.

1. Open `ReviewPing.dmg` and drag **ReviewPing** into **Applications**.
2. macOS blocks the app because it isn't signed with an Apple developer certificate. In Terminal, run `xattr -dr com.apple.quarantine /Applications/ReviewPing.app`.
3. Open **ReviewPing** from **Applications** or Spotlight. Its pull request icon appears in the menu bar and its dropdown opens.

Everything, settings included, is in that dropdown. Opening ReviewPing again, for example from Spotlight, drops it down. When ReviewPing starts at login, it stays in the menu bar without opening.

ReviewPing opens at login unless you switch off **Open ReviewPing at login** in Settings. It registers itself again each time it starts, so an update can't drop it. If macOS asks you to allow it, Settings shows a button to **System Settings > General > Login Items**.

The downloaded app is signed ad hoc, so macOS forgets its Accessibility access after each upgrade. Builds made with `scripts/install-local.sh` keep it (see below).

## Set it up

Click the menu bar icon, then **Settings**. Settings open in the same dropdown. Click **Back** to return to your PRs.

1. **Your GitHub username.** The account your PRs are opened from.
2. **Only these owners.** Optional. Add an organisation, such as `acme`, to skip PRs in your personal repos. Separate several with commas.
3. **Chat link.** Teams has no link for a group chat, but every message has one. In the chat, hover over any message, click **...**, then **Copy link**, and paste it here.
4. **Chat name.** The name shown at the top of the chat, such as `Shop Dev`. ReviewPing only pastes when the Teams window shows this name, so links never land in the wrong chat.
5. **Accessibility.** Click **Open Accessibility settings**. It opens **System Settings > Privacy & Security > Accessibility** with ReviewPing already in the list. Switch it on. ReviewPing also opens this page by itself the first time it needs access, and its warning clears as soon as you switch it on.

ReviewPing only lists PRs you open after its first run. **Start from now** clears the list and starts again.

## Using it

### The message

A new message tags `@everyone`, greets the chat and asks politely for a review:

```
@everyone Hi all, hope you're doing well. When you have a moment, could you please review this PR?

Fix search (shop-evals #29)
https://github.com/acme/shop-evals/pull/29

Thank you!
```

A reminder says "Just a gentle reminder that these PRs are still waiting for review. Could you please take a look when you get a chance?" PRs added to a message you haven't sent yet go below it, with no second tag.

Teams only notifies people when `@everyone` is picked from its list, not pasted. ReviewPing types `@everyone` and clicks **Everyone** in the list that pops up. It never presses Enter, because Enter would send the message. If the list doesn't appear, ReviewPing tells you to type `@everyone` again and pick it yourself before you send. Turn off **Tag @everyone in a new message** in Settings to leave the tag out.


The menu lists every open PR of yours that isn't approved yet, old ones included. Each PR shows its review state: **Needs review**, **Changes asked**, or **No review yet** when the repository doesn't require reviews. Approved PRs move to **Ready to merge**. Merged and closed PRs drop off the list.

New PRs go into the Teams message by themselves. Older ones don't, so the chat isn't flooded on the first run. To share an older PR, open its **...** menu and choose **Add to Teams message**.

A dot before each title shows where the PR is with Teams. Hover over it to see the same in words.

| Dot | What it means |
| --- | --- |
| Blue | Not in Teams yet. ReviewPing pastes it on the next check. |
| Yellow | In the chat's message box. Press Send in Teams. |
| None | An older PR, or one you chose **Don't share this PR** for. |

**Remind** nudges reviewers about PRs that are still waiting. Tick one or more PRs (click the circle or the row, or **Select all**), then click **Remind**. ReviewPing writes one message, "Reminder: these PRs are still waiting for review", with each title and link. It pastes the message into the chat's message box as a draft and also leaves it on your clipboard. It never presses Send. If Teams can't be reached, the reminder is still on your clipboard to paste yourself.

**Check now** looks on GitHub straight away. **Paste into Teams** pastes waiting PRs without waiting for the next check. Turn off **Paste into Teams by itself** in Settings if you'd rather always click it yourself.

ReviewPing skips a paste if the screen is locked, Teams doesn't come to the front, Teams opens a different chat, or the message box can't be found. The menu shows the reason. A locked screen gets the paste as soon as you unlock it. Anything else tries again after 2, 4 and 8 minutes, then waits for the next check. It also skips PRs whose link is already in the message box.

Every start and every paste attempt is written to `~/Library/Logs/ReviewPing.log`, with the reason when a paste didn't go in.

Draft PRs are left out until you mark them ready for review.

### Ready to merge

Approved PRs move to **Ready to merge** at the top of Main, even if they haven't gone into Teams yet. Each one shows who approved it. Click **Merge**, then **Confirm** within 4 seconds, and ReviewPing merges it the way its repository merges, such as squash and merge. A PR with a merge conflict or failing checks shows that instead of the button.

### Notifications

After each check, ReviewPing tells you what changed on your open PRs: approved, changes asked, new comments, a merge conflict, or a check failing. Click a notification to open the PR. macOS asks once for permission. Switch them off under **Settings > Checking**.

### Stand-up

**Stand-up** copies what you did since your last working day (Friday on a Monday), grouped by Jira ticket: PRs you merged, your open PRs and where each one is, and the PRs you reviewed. Paste it into the meeting chat.

ReviewPing does all of this for your GitHub username and the accounts under **Your other accounts** in Settings.

### PR Check

The **PR Check** tab lists other people's open PRs in the repositories under **Settings > PR Check > Repositories to check**, such as `shop-api, shop-web`. They're looked up in the first owner under **Only these owners**, or in your own account when that's empty. Your own PRs and drafts are left out. The row under the tabs narrows the list to one repository. Each one is labelled with its name minus the start they all share, so `shop-api` and `shop-web` become **API** and **WEB**.

Each row shows the author's picture, the PR number and the title. Hover over a picture to see the person's name. The tag on the right says who has reviewed the PR:

| Tag | What it means |
| --- | --- |
| Ready | Nobody has reviewed it yet. |
| Pictures | The people who reviewed it, you first. The dot is green for approved, red for changes asked, grey for a comment and orange when the PR got new commits after that review. |
| Reviewing | A review chat is working on it. |
| In line | Its review chat opens when an earlier one finishes. |

Tick one or more PRs, then click **Review all**. ReviewPing opens one chat in T3 Code per ticket, named after the ticket, such as `PR-SHOP-4936`. PRs of the same ticket share a chat, so a backend and frontend pair is reviewed together. A PR with no ticket in its title or branch gets a chat named after its repository and number, such as `PR-shop-web-1358`. **Select all** ticks the PRs you haven't reviewed, or that changed since your review.

Each chat reviews its PRs with the `code-review-sync` skill and posts the review on GitHub. ReviewPing looks on GitHub every minute while reviews are in progress. Once your review is posted, the tag changes to your picture.

A chat settles itself in T3 Code once its reviews are posted, so finished reviews leave your list of open chats. A chat that couldn't post a review, or that needs an answer from you, stays open.

Four chats run at once. The rest wait in line. PRs still in line are dropped if you quit ReviewPing.

PR Check needs the T3 Code desktop app running and a `code-review-sync` skill installed. The chats open in `~/Code` unless you name the folder that holds your copies of the repositories under **Settings > PR Check**.

## Build from source

You don't need the Xcode app. The Xcode Command Line Tools are enough. Install them with `xcode-select --install`.

```sh
git clone https://github.com/talibilat/review-ping.git
cd review-ping
scripts/install-local.sh
```

`scripts/install-local.sh` builds ReviewPing, copies it to **Applications** and opens it. The first time, it makes a local signing certificate and macOS asks for your password once to trust it. Every build is signed with that certificate, so macOS keeps ReviewPing's Accessibility access across updates. To build without installing, run `scripts/build-app.sh`. It puts `ReviewPing.app`, `ReviewPing.dmg` and `ReviewPing.zip` in `dist/`.

Run the tests with `swift test`.

`Sources/ReviewPingCore` holds the parts that don't need a screen: the GitHub search, the PR list, the chat link reader and the message text. `Sources/ReviewPing` holds the menu bar app and the Teams paste.

## Release

Push a tag such as `v0.2.0`. GitHub Actions tests the code, builds the DMG and publishes it as a release.
