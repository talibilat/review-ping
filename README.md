<h1 align="center">ReviewPing</h1>

<p align="center">
  <b>Your pull requests, politely chased.</b><br>
  A Mac menu bar app that finds your PRs waiting for approval and drafts the review request in your Teams chat. It never presses Send.
</p>

<p align="center">
  <a href="https://talibilat.github.io/review-ping/">Website</a> ·
  <a href="https://github.com/talibilat/review-ping/releases/latest/download/ReviewPing.dmg">Download for Mac</a> ·
  <a href="docs/GUIDE.md">Full guide</a>
</p>

<p align="center">
  <img src="docs/media/hero.gif" width="760" alt="The ReviewPing website's opening screen, with made-up PRs moving around the menu bar icon">
</p>

## What it does

- Every 30 minutes it looks on GitHub for your open PRs that still need approval.
- It opens your Teams chat and pastes each new PR's title and link into the message box. You press Send.
- Approved PRs move to **Ready to merge**, with a Merge button.
- It sends a Mac notification when a PR is approved, gets changes asked or new comments, or hits a conflict.
- **Stand-up** copies what you did since your last working day, grouped by ticket.
- **PR Check** lists your teammates' PRs that need your review, and **Leaderboard** shows who opened the most.

<p align="center">
  <img src="docs/media/how-it-works.gif" width="760" alt="The four steps: check GitHub, spot new PRs, draft in Teams, you press Send">
</p>

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/media/app-tour.gif" width="320" alt="The app's Main, PR Check, Leaderboard, chart and Settings screens"></td>
    <td width="50%" align="center"><img src="docs/media/try-it.gif" width="420" alt="Clicking through the dropdown's tabs on the website"></td>
  </tr>
  <tr>
    <td align="center">The real app, with made-up data</td>
    <td align="center">Try it yourself on the <a href="https://talibilat.github.io/review-ping/">website</a></td>
  </tr>
</table>

## Install

You need an Apple silicon Mac with macOS 14 or later, the Teams desktop app signed in, and the GitHub command line tool (`brew install gh`, then `gh auth login`).

1. [Download ReviewPing.dmg](https://github.com/talibilat/review-ping/releases/latest/download/ReviewPing.dmg), open it and drag **ReviewPing** into **Applications**.
2. The app isn't signed by Apple, so run this once in Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/ReviewPing.app
   ```
3. Open ReviewPing. In **Settings**, add your GitHub username, the Teams chat link and its name, then switch on Accessibility.

The [full guide](docs/GUIDE.md) covers every setting and feature.

## Contribute

Bug reports and pull requests are welcome. You need the Xcode Command Line Tools (`xcode-select --install`), not the full Xcode app.

```sh
git clone https://github.com/talibilat/review-ping.git
cd review-ping
swift test                  # run the tests
scripts/install-local.sh    # build, install and open your copy
```

1. Open an issue first for anything bigger than a small fix, so we can agree on the approach.
2. Make your change on a branch, add a test in `Tests/` when you change behaviour, and check that `swift test` passes.
3. If the app looks different, run `scripts/screenshots.sh` to retake the screenshots. It uses made-up data, so no real names end up in the repo.
4. Open a pull request that says what changed and why.

`Sources/ReviewPingCore` holds the parts that don't need a screen and are tested. `Sources/ReviewPing` holds the menu bar app and the Teams paste. The website is `docs/index.html`, served by GitHub Pages.
