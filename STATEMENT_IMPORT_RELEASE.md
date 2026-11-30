# Statement import: release checklist

Status: I-1 to I-5b built and tested on the test tablet with the PalmPay and
Providus Excel statements. I-6 (PDF) is deferred. This file is the checklist
to run before the feature goes to the shop tablet.

## What the feature does

- Manager Expenses page, Import tab: choose a bank statement (.xlsx or .csv).
- Reads PalmPay and Providus layouts. Any other layout shows "layout not
  recognised yet" and nothing is read.
- Suggests a category per debit, groups the bank charges of each transfer into
  one "Bank charges" line, leaves out money in and fully reversed transfers.
- Nothing is saved as an expense until Post is confirmed.
- Every posted import is kept as a batch. "Earlier imports" on the start screen
  undoes a whole import by voiding its expenses (nothing is deleted).
- Statement rows already posted are shown unticked as "Already posted".

## Known limits (say these out loud before handing over)

1. PDF statements are not supported. Use the Excel or CSV export from the bank.
2. Only PalmPay and Providus layouts. A new bank needs a sample file.
3. A posted expense cannot be edited. Fix a mistake by voiding it (or undoing
   the whole import) and importing again.
4. Money in (credits) is ignored. It does not feed any revenue figure.
5. Rows flagged only because the category is a guess can be posted. They go
   under the category shown (Miscellaneous where nothing matched).
6. Statement checks are shown but never stop you. Read a red banner first.

## Before release

Run on the laptop:

- [ ] `flutter analyze` shows no issues.
- [ ] `flutter test` passes.
- [ ] `git status` is clean apart from `claude.md`, and `git push` is done.

Run on the test tablet with the build you will ship:

- [ ] PalmPay file: import, fix flagged rows, Post. Count and total match the
      summary bar.
- [ ] Providus file: same.
- [ ] Open the same file again: every posted row shows "Already posted" and
      Post stays off until you tick something new.
- [ ] Undo the import: its expenses appear struck through on the Expenses tab,
      and the file imports fresh again.
- [ ] A personal account: its rows start unticked.
- [ ] Settings screen (Finance card, "Statement import settings"): change a type
      mapping, add a name, export the settings, import them back (merge).
- [ ] Backup, then restore: expenses and "Earlier imports" are both back, and an
      already posted row still shows "Already posted".
- [ ] The tablet that still holds old-format expense entries: old entries are
      untouched and an import sits alongside them.
- [ ] A wrong file (a PDF, a random .xlsx): a plain message, no crash.

## Build and install

- Commit on `daily-expenses`, push, take the GitHub build
  (`Printiverse-ReceiptManager (N).zip` containing `app-release.apk`).
- Install over the existing app so saved records stay:
  `adb install -r app-release.apk`. `adb` is in
  `%LOCALAPPDATA%\Android\Sdk\platform-tools`.
- The build must use the same signing key as the installed app, or the
  `-r` install fails. Never uninstall first: that deletes the records.
- Test tablet: serial `R9YT615CEWZ`, package `com.example.receipt_generator`.

## If something goes wrong after release

- A wrong import: Undo it from "Earlier imports". Nothing is deleted.
- One wrong expense: void it from the Expenses tab, with a reason.
- Take a backup before the first real import on the shop tablet.
