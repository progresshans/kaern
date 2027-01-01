# Changelog

What changed in each version of Kaern. A version's section is what its update window and GitHub release show.

## [Unreleased]

### New

- Pull requests: a repository on GitHub has a Pull Requests section in the sidebar, with All, Mine, and Review for the
  ones waiting on your review. Each says where it stands by its color: something failed, it waits, or nothing is in its
  way. The one from the branch you're on has a ✓.
- All Pull Requests (also View › Pull Requests) opens the list, as wide as the window: how each one's checks and reviews
  went, who reviews, the branches and the last update, open ones or closed ones, with a filter for number, title, author
  and branch. With nothing open it says what your branch has for a new one, and shows the ones closed last.
- A click opens a pull request in Kaern: its conversation in the center, with tables, pictures, code and folded parts as
  on GitHub, and what it is in the right panel, with its reviewers, checks, labels and files and where it stands.
  Unresolved shows what's still open, Mine what you took part in. What came in since you last looked is counted, with
  the way to it.
- Its changes are the diff GitHub shows, made on your Mac: side by side or in one column, with the conversations under
  their lines, all commits or one. The panel's file list, ‹ › and the arrow keys go from file to file. Nothing is
  checked out for it, and no branch is made.
- You can write on it from Kaern, in Markdown: comment, answer, resolve, react, and change or delete what's yours. In the
  changes, the + on a line (⇧-click another for several) or the button on a file starts a conversation, sent right away or
  with your review: Comment, Approve or Request Changes. Viewed folds a file and brings up the next one. The panel asks for
  reviews, runs failed checks again and marks your draft as ready for review.
- What you haven't sent stays as a draft, also when Kaern quits or there's no connection. Nothing goes out by itself.
- Sign In with Browser signs you in on github.com, without a token to make first. Kaern keeps the sign-in in your Keychain,
  renews it by itself, and fetches and pushes over HTTPS with it too. A personal access token works as before.
- Check Out on a pull request gets you its branch. One from a fork gets a branch that follows the pull request, so Pull
  brings its new commits, without adding the fork as a remote. Uncommitted changes can go into a stash first, and ⌘Z takes
  all of it back. One that conflicts says in which files, and Merge starts on resolving them on your Mac.
- The pull request of the branch you're on is in the toolbar, with its checks and reviews. Every branch that has one shows
  it on its row in the sidebar and on its label in the graph, in the color of where it stands. A merged one shows that the
  branch can go.
- They're read with your GitHub sign-in (Settings › Accounts, or Sign In… in the section), again when you come back to
  Kaern, after a push, and every few minutes. The last list and the pull requests you opened stay on your Mac, so
  they're there at once and without a connection, and signing out removes them. With a fork and its original among the
  remotes (`upstream`), the original's pull requests show, and a menu by the repository's name in the list switches to the
  fork's own.

### Improved

- The turning ring on a tab and in the status bar costs next to no processor time while a fetch or a push runs.

### Fixed

- Create Pull Request… starts in the repository that has the branch, also when that isn't the default remote's.
- ⌘Z after deleting a branch brings back what it tracked, also when that branch is gone from the remote.
- What you staged after Stash Changes stays staged when ⌘Z can't take the stash out beside it.
- Line numbers from 1000 on have no comma anymore in blame and in the conflict editor.
- The toolbar and status bar stay visible when a conflict or search bar appears, even with long lists of
  branches or changed files. In short windows, scroll the sidebar or file panel to reach the remaining controls.

## [1.0.2] - 2026-12-02

Open in your editor, an agent or a terminal, colored code in diffs, ssh's questions in a window, deleting tags and
Restore Version, with smoother diffs and many fixes.

### New

- An Open button in the toolbar opens the repository in your editor, VS Code for example, and shows that editor's
  icon. Its ▾ opens it in another editor, in an agent, in Finder or in the terminal. ⌥E, ⌥O and ⌥T do the same from
  the keyboard.
- The agents you have show up in the Open menus by themselves: Claude Code and Codex (in their apps, the Claude app
  and ChatGPT, or in a terminal), Kiro CLI, Gemini CLI, Cursor Agent and Copilot CLI. From a file's menu, Claude Code
  and Codex start with the file named in their prompt.
- Review has an Open button too: it opens the file you're looking at in your editor at its first change, and so does
  ⌘↓. For a commit's file, its ▾ also opens that commit's version as a read-only copy. The files' right-click menus
  have Open in and Open With.
- Settings › Open In: choose the editor and the terminal, leave out of the Open menus what you don't use, and add
  any other app, a command to run in your terminal, or a link (Customize Menu… in the ▾ goes there). Open in
  Terminal used to always open Terminal.
- Delete a tag from its right-click menu, in the sidebar or the history. Delete takes it from your repository, and
  ⌘Z brings it back. Delete Here and on origin… takes it from the remote too, after asking.
- Put a file back the way a commit has it: right-click the file in that commit and choose Restore Version at….
  It lands in your changes, unstaged. The file's own changes go to Stashes first, and ⌘Z puts everything back. A
  file the commit deleted comes back as it was just before.
- When ssh needs to ask something, Kaern asks you in a window: your SSH key's passphrase, whether to trust a server
  it hasn't seen (with its key's fingerprint), or a security key's PIN. Cancel ends the command without an error.
  Kaern can remember the passphrase in your Keychain; Settings › Advanced lists the keys and forgets them.
  Auto-fetch never asks: a locked key pauses it, and the status bar says why.
- Diffs color the code by its language: keywords, strings, comments, numbers, types and functions, in Review, Focus,
  file history and stashes, with the colors of Xcode's default themes. Swift, Objective-C, C and C++, C#, Java,
  Kotlin, Go, Rust, JavaScript and TypeScript, Python, Ruby, PHP, shell scripts, SQL, HTML and XML, CSS, JSON, YAML,
  TOML, Markdown, Dockerfiles, Makefiles and more. Settings › Diff turns it off.

### Improved

- A branch or tag name that doesn't fit can be read whole: rest the pointer on it. In the history, a label that
  its column cuts short unfolds over the graph, the way the "+2" list does. In the sidebar, the row is drawn as wide
  as its name needs, on over the history beside it.
- With many branches or changes, every list is still a glance away. The sidebar's headers stay in view and each of
  its sections scrolls on its own, and so do the panel's Unstaged Files and Staged Files. While everything fits,
  nothing changes. When it doesn't, drag the line between two of them to give one more room; Kaern keeps the
  heights for next time, and a double-click on the line shares the room out again.
- Diffs scroll with less work: a file's lines take about a third less to bring into view, a file of many small
  hunks about 40 % less, and All Files over many files about half. It shows most where scrolling a long diff
  stuttered.

### Fixed

- When Stop ends a Git command, it also ends a hook or tool Git has just started. A command that
  doesn't end when asked is ended by force after 10 seconds.
- Stopping an operation from Activity or the Command Log while Kaern puts uncommitted changes aside brings them
  back with their staging intact. This applies to merge, rebase, pull, Reset Hard and removing a worktree.
- The sidebar's Submodules show where a moved submodule came from (2.6.4 → 2.7.0) also when Git's status leaves
  the submodule out, as it does with `ignore = all`. It read "?" before.
- Quick Look opened again right after closing it (Space twice in a row) stays open. Before, it closed again at
  once.
- Hooks find what your login shell finds. Kaern runs git with your login shell's PATH, as Terminal does, so a
  pre-commit hook that calls npx, lint-staged or a tool from nvm, mise or `~/.local/bin` no longer fails with
  "command not found" in Kaern only. The Command Log says when a command ran with it.
- Discard keeps a file that `git rm --cached` left on disk. Git lists such a file twice, as a staged deletion and
  as a new file. Discarding the deletion put the committed file over it, and ⌘Z then deleted it. Now what was in
  the file goes to Stashes with the rest, and ⌘Z brings it back. The same goes for a new file at a renamed file's
  old name.
- Discard leaves what has taken a deleted file's place: a folder there with files of its own, or a file where the
  deleted file's folder was. Git removes those to put the file back, so Kaern stops and names what is in the way.
- Before a repository's first commit, Discard deleted a new file without a copy, since git can't make a stash yet.
  It discards nothing there now and says why.
- Discarding a file that became a folder of files, or a folder that became a file, works. It stopped with an error
  before.
- An SSH failure says what happened. A key with a passphrase, or a server ssh hadn't seen, used to read as "SSH
  key not accepted". A server whose host key changed now says how to check it.
- Blame on a file that a commit deleted, from that commit's right-click menu, shows the file as it was before the
  commit. It showed an empty blame.
- A line number of five digits (from line 10,000 on, or a shorter one with a big diff font) no longer wraps onto a
  second line and makes its row twice as tall: it is drawn a little narrower.
- In Split, when the diff's width leaves half a pixel over, the line between the two sides is straight. It stepped
  a pixel left and right from row to row.

## [1.0.1] - 2026-11-19

Resizable panes, worktrees in tabs of their own, Finish Feature and zoom, with smoother scrolling and many fixes.

### New

- Drag the edge of the sidebar, the panel on the right or Focus's drawer to resize it, and the list of repositories
  when they're in one. They grow as far as the window allows, leaving the middle at least 400 points. Double-click
  the edge to put it back. Kaern keeps the sizes for next time.
- ↑ and ↓ move through the files of a commit or of your changes once you click one, in the panel and in Focus's
  drawer. Held down, they keep going, in the history too. Back from Review, the history takes them without a click.
- When several branches or tags point at one commit, the history shows one label and "+2". Rest the pointer on it
  and every label unfolds in a list, with its whole name and its right-click menu.
- Double-click a branch's label in the history, or in its "+2" list, to switch to it, as in the sidebar. A remote
  branch's label checks out a local branch that tracks it.
- Double-click a worktree in the sidebar, or a branch checked out in one, to open that worktree in a tab of its
  own. Right-click a worktree to open it, show or copy its folder, lock it, or remove it with or without its
  branch. A branch checked out in another worktree offers Open Worktree instead of Checkout, and no Delete while
  that worktree is there.
- Finish a feature branch in one step, as Gitflow has it: right-click a `feature/…` branch (or Branch › Finish
  Feature…) in a repository with a `develop` branch. Kaern merges it into develop with a merge commit whose message
  you write, can replay it on develop first and delete it afterwards, and keeps those choices for the repository.
  Each step can be taken back with ⌘Z.
- View › Zoom In (⌘+), Zoom Out (⌘−) and Actual Size (⌘0) make Kaern's text, rows and spacing larger or smaller,
  from 80% to 150%, in every window. Kaern keeps the zoom for next time.

### Improved

- Scrolling the history is smoother, and Kaern does less in the background: a refresh starts only for files that
  count (not ones Git ignores), and the graph is rebuilt only when something in it changed.
- Coming back to a tab takes about a third of the work: Kaern keeps the screens of the five tabs you used last,
  as you left them, instead of building them again.
- Review opens on thousands of changed files without stopping the window. It lists the first 40 files, with
  "N more" for the rest, and loads diffs as you scroll.
- When Create New Repository can't publish to GitHub, the repository still opens, and a sheet says what was made
  and what is left, with Try Again and Not Now. Trying again after a failed push only pushes.
- Publish to GitHub shows the name GitHub will give the repository, and asks for that one.
- An error from git is easier to read: its advice about access rights is on one line, apart from what went wrong.
- Sign Out asks first.
- The branch you're on stays in its place in the sidebar, inside its folder, instead of moving to the top. A folded
  folder that holds it shows a check.
- In a narrow panel, a file whose folder doesn't fit shows just its name, without a sliver of the folder.

### Fixed

- A commit far down a long history stays selected through a refresh.
- After closing several tabs, the right one is picked, and groups stay in place.
- A file whose name looks like a pattern is taken as that file.
- A new sign-in shows in sheets that are already open.
- Cancelling Sign In during its check no longer adds the account.
- Undoing Create Branch from Stash puts the stash back.
- The list of remote branches shows more when scrolled to "N more".
- A tag called "v" no longer stops the suggestion for the next tag name.
- Interactive Rebase warns that Push will need Force Push whenever commits already on the remote would change:
  when a Squash or Fixup folds into one, when they trade places, or when they go onto a branch that has moved on.
  Choosing another branch in Onto, such as the upstream, no longer warns when they stay as they are.
- A repository you've just cloned counts as fetched when it was cloned: the status bar no longer says "Not fetched
  from origin yet", and the Repositories window shows the time. Before a worktree's first fetch, its tab shows when
  the repository was last fetched.
- And many smaller fixes.

## [1.0.0] - 2026-11-13

The first release of Kaern, a native Git client for macOS. Free and open source.

- **Every repository in reach.** Repositories open in tabs, in a list beside the history, or behind one toolbar button,
  and related ones can share a group. The windows and tabs you had open come back the next time.
- **A history you can read.** Branches keep their colors, runs of bot updates fold into one row, signed commits show
  who signed them, and search and Quick Open find any commit, branch or file.
- **See exactly what changed.** Split or unified diffs down to the word, images compared side by side, with a swipe or
  as an onion skin, and the history and blame of every line.
- **Commit exactly what you mean.** Stage single lines, and take back almost anything with ⌘Z: discarded changes are
  kept in Stashes.
- **Branch, merge and rewrite with confidence.** Compare branches, rebase interactively, resolve merge conflicts side
  by side, and work in several worktrees.
- **Nothing hidden.** Kaern runs the git you already have, with your config, your hooks and your SSH keys, and its
  Command Log shows every command it ran. It needs no account.

Kaern needs macOS 26 or later on a Mac with Apple silicon, and keeps itself up to date.
