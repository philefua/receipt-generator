# CLAUDE.md — Receipt Generator (Printiverse): Architectural Blueprint

> Internal reference document for AI-assisted development on this project.
> Business: Printiverse (custom digital printing, Benin City, Edo State, Nigeria).
> Last updated: 2026-11-27 (after the finance work, handoff phases 1 to 12).

---

## 1. Project Overview and Tech Stack

### 1.1 What This App Is

Receipt Generator (launcher name **Printiverse**) is a single Flutter application with two integrated sides:

- **Cashier Frontend**: open point-of-sale screen used to record sales, print and share receipts, take balance payments against earlier sales, and log expenses.
- **Manager Backend**: password-protected admin area for business configuration, products, sales history export, cloud sync, and the **Finance** area (expenses, assets, loans, financial reports, backup and restore).

Target devices: Android phones and tablets (primary test device: Samsung Galaxy Tab A8, model SM X205). Responsive layout adapts between phone (stacked) and tablet (side-by-side).

The app is a generic product: other print shops can use it. Business name, address, phone, currency and categories come from Settings, never from hardcoded values in new code.

### 1.2 Core Tech Stack

| Layer | Technology |
|---|---|
| Framework | Flutter (Dart), Material 3 |
| State management | `provider` (single `ChangeNotifier`: `AppStateController`); finance features use singleton repositories (see Section 6) |
| Local persistence | `hive` / `hive_flutter` (NoSQL, one box per data type, generated adapters) |
| Printing | `flutter_classic_bluetooth` (RFCOMM/SPP) + `esc_pos_utils_plus` (ESC/POS bytes) |
| Sharing | `share_plus` (Excel and backup files; pinned to 12.x because of a `win32` conflict with `file_picker`), `url_launcher` (WhatsApp `wa.me` deep links) |
| File picking | `file_picker` (choose a backup file to restore) |
| Permissions | `permission_handler` |
| Excel generation | `excel` 4.0.6 (writes formulas but no cached formula results) |
| Cloud | `google_sign_in`, `googleapis`, `googleapis_auth`, `http` |
| Utility | `intl`, `uuid`, `crypto`, `path_provider`, `csv` |
| Licensing | `cryptography`, `base32` |
| Build/CI | GitHub Actions (`ubuntu-latest`), Flutter pinned to 3.44.6 |

### 1.3 Local Development Environment (VS Code, Windows)

- Flutter SDK at `C:\flutter\flutter`, on PATH via `%FLUTTER_HOME%\bin`.
- JDK: Android Studio's bundled JBR, referenced via `JAVA_HOME`.
- Android SDK via Android Studio; licences accepted; `cmdline-tools` installed. `adb` is **not** on PATH; use `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe`.
- Git installed separately; identity set via `git config --global`.
- Local builds work (`flutter build apk --release`), but the canonical build path is GitHub Actions.
- **Editing workflow convention**: full-file replacements, never line-level snippets. Terminal commands are given **one per step**, never chained.

### 1.4 GitHub Setup

- **Repository**: `philefua/receipt-generator`.
- **Branch**: all finance work is on `daily-expenses`. It is **not yet merged to `main`**. Merge only after the tablet regression checklist (Section 8.2) passes.
- **CI/CD**: `.github/workflows/build_apk.yml` builds a signed release APK on pushes to `main`/`master` and to `daily-expenses`, and uploads it as a workflow artifact.
- **Signing**: permanent release keystore, stored **only** as base64 in GitHub Actions secrets (`RELEASE_KEYSTORE_BASE64_V2`, `RELEASE_KEYSTORE_PASSWORD_V2`, `RELEASE_KEY_ALIAS`). Never committed. Never change the keystore, alias or `applicationId` (`com.example.receipt_generator`).
- `.gitignore` excludes `/secrets/`, build artifacts and IDE folders.
- Distribution: sideloaded APK, installed manually per device.
- **Debug and release builds are signed with different keys.** An APK from `flutter run` cannot be installed over a GitHub release APK (or the other way round) without uninstalling, and uninstalling erases the app's local data. Always make a backup file first.

---

## 2. API Endpoints and Integration

### 2.1 Google Cloud Project

- One Google Cloud project with the Google Drive API enabled. OAuth consent screen: External, Testing status (only listed test users can sign in; an "unverified app" warning is expected).
- **Scope in use**: `https://www.googleapis.com/auth/drive.file` only (files the app itself creates). No Sheets API scope is used.
- **Android OAuth client**: package `com.example.receipt_generator`, tied to the **release** keystore's SHA-1. A `flutter run` (debug) build fails Google sign-in with `ApiException: 10` unless the debug key's SHA-1 is also registered.

### 2.2 Authentication

- `google_sign_in` handles sign-in UI. `GoogleDriveService.trySilentSignIn()` restores a previous session on launch and when the Backup & Restore screen opens.
- Requests use a small `http.BaseClient` subclass that injects the account's auth headers.

### 2.3 Drive Service: `lib/services/google_drive_service.dart`

- `uploadExcelBackup({bytes, fileName})`: uploads the receipt-history Excel export (new file each time). **Kept unchanged.**
- `createProductSheet()` / `exportProductSheetAsCsv(fileId)`: the product list is a native Google Sheet created by the app (CSV imported through Drive) and read back as CSV through Drive's export. This is how product sync works under `drive.file`.
- `uploadBackupFile({bytes, fileName})`, `listBackupFiles()`, `downloadFile(fileId)`: the full app backup (`Printiverse_backup_*.json`, MIME `application/json`). Listing only shows files this app uploaded to the signed-in account.

### 2.4 Product Sync Orchestration

- `AppStateController.replaceProductPresetsFromSync()` matches rows by case-insensitive name, updates prices, adds new presets and **soft-deletes** presets no longer in the Sheet.
- On every launch `RootShell` runs `_runAutoSyncIfDue()`: silent sign-in, then (if due, rolling 24 hours) the receipt-history Excel upload and the product sync. All failures are swallowed so the cashier is never interrupted. This history upload and its `lastBackupAt` value are **separate from** the new full backup (Section 7).

### 2.5 WhatsApp

- `wa.me` deep links via `url_launcher`; no WhatsApp Business API. Used to share a formatted text summary of a receipt (sales and balance receipts).

---

## 3. Folder and File Structure

```
receipt-generator/
├── .github/workflows/build_apk.yml
├── android/                      # applicationId com.example.receipt_generator
├── lib/
│   ├── main.dart                 # entry, adapter registration, startup restore hook, RootShell, auto-sync
│   ├── models/                   # business_settings, product_preset, cart_item, receipt (+ receipt item), license_state
│   ├── state/app_state_controller.dart
│   ├── services/                 # thermal_printer, whatsapp_share, google_drive, google_sheets, license_service
│   ├── pages/                    # frontend_page, backend_page, printer_setup, receipt_history, product_picker, license_lockout
│   ├── widgets/receipt_preview_widget.dart
│   ├── utils/discount_code_util.dart
│   └── features/finance/         # all finance code (Section 6.6)
├── test/                         # see Section 8.1
├── pubspec.yaml
└── analysis_options.yaml
```

### 3.1 Key File Responsibilities

| File | Responsibility |
|---|---|
| `app_state_controller.dart` | Settings CRUD, product CRUD and sync merge, cart math, receipt finalisation (write-once), history queries, history-backup due checks. Opens `settings_box`, `products_box`, `receipts_box`. |
| `receipt.dart` | The **immutable** `Receipt` / `ReceiptItem` models. Balance-payment data was added as new nullable, higher-index fields; receipts saved earlier still read back as sales. |
| `business_settings.dart` | Single Hive record: business info, currency, Sheet ID, `lastBackupAt` and `lastSyncAt` (these two belong to the Excel history upload), manager password hash. |
| `thermal_printer_service.dart` | Owns the only Bluetooth connection; builds the ESC/POS stream. |
| `finance_boxes.dart` | The one place that knows every finance box and Hive typeId. `allBoxNames` drives backup and restore. |

---

## 4. Requirements and Rules

### 4.1 Core Features

- **Cashier Frontend**: business header, customer form (international WhatsApp number `+\d{8,15}`), items (preset picker or manual), discount %, optional coupon reference, partial deposit with auto balance owed, payment method, Process Receipt, Print and Share (independent). Also: **balance-payment mode** (a separate, opt-in path; "Sale" is the default and runs the original code path) and a single **Log Expense** button (switchable off by the manager).
- **Manager Backend** (password-gated, SHA-256 hash, default `admin123`): business information, change password, preset products (add, edit, soft-delete, bulk import), Excel history export, Google Sync card (connect, Backup Now, Sheet link, Sync Now), and the **Finance card** (Section 6).
- **Receipt History**: read-only, newest first, detail and reprint.
- **Printer Setup**: OS-paired devices only; `bluetoothConnect` permission only.
- **Immutability**: once `finalizeAndSaveReceipt()` writes a receipt, nothing edits or deletes it. Later facts (balance payments, write-offs, manual links) attach through **new** records.

### 4.2 Coding Preferences and Conventions

- Full-file replacements over snippets, especially for YAML, Hive models and any drifted file.
- One command per terminal step. One file, one instruction at a time while debugging.
- `flutter analyze` must show **No issues found** and `flutter test` must pass before any commit. Treat info-level hints as issues.
- Hive field additions need a `build_runner` pass (`dart run build_runner build --delete-conflicting-outputs`) after model and controller changes are both in place.
- Never change an existing Hive `typeId`, field index or field type. New fields use new, higher indexes and are nullable or defaulted.
- New code goes in new files and boxes. Edit existing files only at minimal hook points.
- Soft-delete or void is the pattern for every "remove" action. No hard deletes of business records.
- Background automation never shows errors to the cashier.
- Never paste keystores or secrets into chat. Exposed material is regenerated, not scrubbed.
- Check `flutter pub outdated` when a plugin bug is suspected. Do not upgrade packages or Flutter without flagging it.
- New finance entry points are wrapped so a failure shows a friendly message and returns, never crashing the app.

### 4.3 Lessons Learned (do not repeat)

- **Hive returns an already-open box only for its exact type.** `Hive.box(name)` or `openBox<dynamic>(name)` on a box opened as `Box<Receipt>` throws "already open and of type Box<Receipt>". Tests that open boxes untyped will not catch this. `BackupService._liveBox` tries each real model type.
- **Restores must never swap data under a running app.** They are staged, then applied at the next launch before any box opens.
- **Sharing files to WhatsApp**: a report file saved in the temp folder, with hyphens in its name and an explicit MIME type, did not appear in WhatsApp. Matching the history export's pattern (documents folder, plain name, no MIME type, bytes written the same way) worked. Gmail could not attach shared files on the test tablet even for the original history export, so Gmail is not a reliable test target.
- A debug install over a different-signed install fails, and `flutter run` then uninstalls the old app, erasing its data. A tablet with low free space fails with `INSTALL_FAILED_INSUFFICIENT_STORAGE` (the debug build is large). Free about 1 GB, or test with the CI release APK.
- Terminal output wraps and truncates. For long output, paste in separate messages or send through `| Out-File file.txt`.

### 4.4 Known Platform Constraints (accepted)

- WhatsApp cannot pre-attach an image to a contact; the app shares formatted text.
- A fully offline app cannot guarantee tamper-proof time. Mitigation only.
- Google "Testing" status limits sign-in to listed test users.
- Bluetooth Classic reliability varies by printer. `flutter_classic_bluetooth` works with the Xprinter XP-P300.
- Excel files written by the `excel` package contain formulas with **no cached results**. Some phone previewers show formula cells blank; open in Excel or Google Sheets. The Notes sheet says so.

---

## 5. Licensing (existing module, do not modify)

A trial and licence system exists: `LicenseState` (Hive typeId 4, box `license_state`), `LicenseService`, `LicenseLockoutPage`, and silent device registration at launch. It uses Ed25519-signed activation codes bound to the device. **Completing the licensing system is separate work.** Do not change `ANDROID_ID` use, the signed payload format, storage keys or the embedded public key. The licence box and Google tokens are **excluded** from backups, so a restored device needs its own licence.

---

## 6. Finance Area (`lib/features/finance/`)

### 6.1 Access

All of this sits behind the Manager password, through the **Finance card** in the Manager Backend: Expenses, Unmatched balance payments, Settle with adjustment, Assets, Loans, Reports, Backup & Restore and Finance Settings. Cashiers get only: **Log Expense** (their own expenses for today, read-only list) and the balance-payment mode. There is no route from the cashier side to Reports, Assets, Loans or Backup.

### 6.2 Hive typeIds in use (whole app)

| typeId | Model |
|---|---|
| 0 | BusinessSettings |
| 1 | ProductPreset |
| 2 | ReceiptItem |
| 3 | Receipt |
| 4 | LicenseState |
| 5 | Old daily-expenses `Expense` (retired, never reused) |
| 6 | FinanceSettings |
| 7 | ExpenseCategory |
| 8 | AssetCategory |
| 9 | ReceiptLink |
| 10 | StockCount |
| 11 | Asset |
| 12 | Loan |
| 13 | LoanTransaction |
| 14 | Expense (reworked model) |

Next free typeId: **15**.

### 6.3 Boxes

| Box | Holds | In backup |
|---|---|---|
| `settings_box` | BusinessSettings | Yes |
| `products_box` | ProductPreset | Yes |
| `receipts_box` | Receipt (immutable) | Yes |
| `license_state` | LicenseState | **No** |
| `finance_settings_box` | FinanceSettings | Yes |
| `expense_categories_box` | ExpenseCategory | Yes |
| `asset_categories_box` | AssetCategory | Yes |
| `receipt_links_box` | ReceiptLink (links, write-offs, manual matches) | Yes |
| `stock_counts_box` | StockCount | Yes |
| `assets_box` | Asset | Yes |
| `loans_box` | Loan | Yes |
| `loan_transactions_box` | LoanTransaction (repayments) | Yes |
| `finance_expenses_box` | Expense (new). The old `expenses_box` (typeId 5) is never read. | Yes |
| `petty_cash_box` | Petty cash top-ups (`pc_...`) and cash-outs (`po_...`), one JSON text per record, plus one setting `cfg_auto_sales_from` (no adapter, no typeId; typeId 15 is still free) | Yes |
| `backup_meta_box` | Strings: last backup time, last restore result | No (device-specific) |

Finance boxes open fault-tolerantly (`FinanceBoxes.openAll()` never throws; failures are listed in `FinanceBoxes.failures`). A new box must be added to `FinanceBoxes.allBoxNames` (or `BackupService.appBoxNames`), or backups will miss it.

### 6.4 Money and Dates

Receipts store money as `double`. The finance models, report engine and report adapter use **integer minor units** (hundredths; fields named `*Minor`), converted at the adapter. Dates are whole days. A report period includes both end dates.

### 6.5 Definitions (what the reports mean)

- **Sale revenue**: the sale total less discount, counted on the sale's date. A **balance-payment receipt** (its own `-B` daily serial, so sale serial capacity is unaffected) is **not** a sale. It is cash received against an earlier sale and reduces Receivables.
- **Balance payments**: new receipts linked to the original sale by structured data. Over-payment beyond the outstanding balance is rejected. Older typed balance payments are matched best-effort; anything ambiguous goes to the **Unmatched Balance Payments** list with suggestions, and the manager links it manually (written to `receipt_links_box`, never into the receipt).
- **Settle with adjustment**: the manager closes a customer's leftover balance with a reason. It reduces revenue and Receivables, moves **no cash**, and cannot exceed the outstanding amount.
- **Expense groups**: Direct costs, Operating costs, and **Not in P&L** (owner drawings, tax remittances). Not in P&L entries leave the business as cash (Cashflow) but never reduce profit and are excluded from expense totals. Expenses are never edited or hard-deleted; the manager **voids** with a reason, and voided expenses are excluded from reports but kept.
- **Assets**: bought through the Assets page, not Expenses. Capitalised (investing cash out, not charged to P&L). **Depreciation** is computed from the register (straight-line default, reducing-balance option), a non-cash P&L charge. Retiring an asset records proceeds; gain or loss = proceeds minus net book value, a P&L line. Opening-balance assets cause no cash movement.
- **Loans**: received through the Loans page. Cash in (financing) and a liability, never income. Each repayment splits into **principal** (reduces the loan, not an expense) and **interest** (finance cost in P&L). A repayment cannot exceed the outstanding principal. Opening-balance loans cause no cash movement.
- **P&L order**: revenue, less settlement adjustments, less direct costs (opening stock + purchases − closing stock when stock counts exist) = gross profit; less operating expenses = operating profit before depreciation; less depreciation, plus or minus disposal gain or loss = operating profit; less interest = net profit before tax; estimated tax; net profit after tax.
- **Cashflow order**: opening cash; operating in (sale deposits and balance payments) and out (expenses paid, tax remittances); investing (asset purchases, disposal proceeds); financing (loans received, principal repaid, interest, owner drawings); net change; closing cash = opening cash + net change.
- **Filing Figures**: a generic, configurable sheet of prepared figures (turnover, costs, depreciation, interest, VAT summary when enabled, receivables, stock, asset net book value, loans). It is not a tax return and has no country-specific rules.

- **Petty cash**: a float of cash kept apart from the till. It is never stored; it is worked out each time: every non-voided top-up, plus the cash sales, minus every non-voided cash-out, minus every non-voided expense whose paid-from is `Cash` (`pettyCashPaidFrom` in `petty_cash_math.dart`, matched ignoring case; "Cash" cannot be removed from the paid-from list), whoever logged it. It can be negative; a warning shows and nothing is blocked. Nothing here touches the P&L or Cashflow: sales and Cash expenses count there as they always did.
  - **Top-ups** (source Bank withdrawal or Other, optional note) are added by the manager from the Expenses page ("Add cash to petty cash") or by the statement importer. Source "Cash sales" still reads on old top-ups but the form no longer offers it.
  - **Cash sales are automatic**: each non-voided receipt paid by Cash adds what was paid at the time (the deposit; a sale with zero deposit and zero balance owed counts as paid in full; a balance payment counts its whole amount), the same figure the Cashflow reads (`cashReceivedMinor`). Only receipts dated on or after `cfg_auto_sales_from` count, so sales already moved in by hand are not added twice. It is set to the first top-up's day when petty cash starts, to today for a shop that started before it existed (`ensureAutoSalesStart`, run in `FinanceBoxes.openAll`), and the manager can change it from the Petty cash card ("Change"). Nothing counts while it is unset.
  - **Cash-outs** (reason Banked, Taken by owner or Other, optional note) are for cash that leaves the float without being an expense. An expense is never entered as a cash-out: it goes on the Expenses page so it reaches the reports. A top-up or cash-out is never edited; the manager voids it with a reason. The History page lists both.
  - The Summary shows the float at the period end, and only once a non-voided top-up exists. Old Cash expenses make the float start negative, so start it with a dated "Other" top-up as an opening float.
- **Statement import and petty cash**: a spending row can be marked "Cash withdrawal (petty cash)". It posts a top-up (id `pc_...`) and no expense. The ledger remembers the row, the batch keeps `pettyCashIds`, and Undo voids the top-up. A row cannot be both split and a withdrawal.

### 6.6 Finance Folder Map

```
lib/features/finance/
├── finance_boxes.dart            # boxes, typeIds, safe opening
├── finance_repository.dart       # settings, categories, seeds
├── expense_repository.dart       balance_repository.dart
├── petty_cash_repository.dart    petty_cash_math.dart (pure Dart; cash sales, cash-out reasons, float)
├── legacy_link_repository.dart   settlement_repository.dart   writeoff_totals.dart
├── asset_repository.dart  asset_rules.dart  depreciation.dart
├── loan_repository.dart   loan_math.dart
├── balance_receipt_view.dart  balance_receipt_printing.dart
├── report_period.dart  report_inputs.dart  report_data.dart
├── report_engine.dart            # pure Dart, no Flutter/Hive
├── report_adapter.dart           # reads Hive, builds engine input
├── report_workbook.dart          # .xlsx builder
├── backup_service.dart           # backup, staging, startup restore
├── models/    asset, asset_category, expense, expense_category, finance_settings,
│              loan, loan_transaction, receipt_link, stock_count  (+ .g.dart);
│              petty_cash_topup, petty_cash_out (plain classes, JSON, no adapter)
├── screens/   expenses, expense_categories, cashier_expense, balance_payment,
│              unmatched_balance_payments, settle_balances, assets, loans,
│              loan_detail, finance_settings, reports, backup
└── widgets/   finance_hub_card, log_expense_action, expense_form, asset_form,
               loan_form, repayment_form, balance_payment_button, balance_receipt_preview,
               petty_cash_card, petty_cash_form, petty_cash_out_form   (screens/ also has petty_cash_history)
```

### 6.7 Reports

Manager > Finance > Reports: pick a period (this month, last month, this quarter, this and last financial year from the Finance Settings start month, or custom dates), **Build report** shows a summary, **Share Excel file** writes `Financial_Report_YYYYMMDD_to_YYYYMMDD.xlsx` and opens the share sheet. If a backup is due, the manager is asked to back up first.

Workbook tabs, in order: Summary, Sales, Expenses, P&L, Cashflow, Receivables, Fixed Assets & Depreciation, Loans, Filing Figures, Unmatched Balance Payments (only when something is unmatched), Notes & Assumptions. Totals, subtotals and the P&L and Cashflow arithmetic are real formulas; settlement adjustments, stock values, the Cashflow source lines and the day, month and category breakdowns are values written by the app. The P&L ends with a check line comparing the formula net profit with the engine's figure; **Difference must read 0.00**. Sheet names with `&` are quoted in formulas. The business name, address, phone and currency in the header come from Business Information, and the Tax ID from Finance Settings (blank if not entered). The app version prints blank because the project has no `package_info_plus`.

---

## 7. Backup and Restore (`backup_service.dart`, `backup_page.dart`)

- **Backup file**: one JSON file, `Printiverse_backup_YYYYMMDD_HHMMSS.json`. Envelope: `format` ("printiverse-backup"), `schemaVersion` (currently 1), `appVersion`, `createdAt`, `boxes` (each with `name`, `records`, `bytes`, `sha256`, base64 `data` = the box's own Hive file, copied byte for byte), and a `checksum`. It is copied from the box files so a record comes back exactly as saved.
- **Create**: Backup & Restore > Create backup file (share sheet) or Back up to Google Drive (full file upload). Either records "last backup" in `backup_meta_box`. The old Excel history upload does not.
- **Reminder**: a backup is flagged when none exists, when the last is 7 or more days old, or when a new financial year has started since the last backup. Shown on the Backup screen and the Finance card, and before a Reports export.
- **Restore** (file picker or Google Drive): the file is checked (format, schema version not newer than the app, SHA-256 per box and overall, every box name known), staged, and each part is opened as a temporary box to confirm records read and counts match. The manager sees backup and current counts side by side and must type **RESTORE**. The app then asks to be closed and reopened.
- **Applying** (`BackupService.applyPendingRestore()` in `main()`, after adapters are registered and before any box opens): snapshot the current files to `backup_snapshots/pre_restore_*` (newest 3 kept), swap the files in, reopen each box to verify counts, and **roll back from the snapshot on any failure**. Boxes missing from an older backup come back empty. The result is stored and shown on the Backup screen.
- **Not included**: the licence box, Google tokens. A new device needs its own licence, Bluetooth pairing and Google sign-in.
- **Drive restore only lists files this app uploaded** to the signed-in account (`drive.file` scope).
- Moving to a new device: install, restore the backup, check the counts, request a licence, pair the printer, connect Google, print a test receipt.

---

## 8. Testing

### 8.1 Automated (`flutter test`, all passing at last run)

`asset_depreciation_test`, `loan_math_test`, `report_engine_test`, `report_sheets_test`, `report_adapter_test`, `report_workbook_test` (with `report_fixtures`), `backup_service_test` (round trip, refused files, failed-restore rollback, unconfirmed restore ignored, reminders), `receipt_legacy_compat_test`, and the earlier expense, balance and legacy-matching tests. Tests do not cover typed-box access on a real device, Google sign-in or sharing; check those on the tablet.

### 8.2 Manual regression checklist (tablet)

1. Normal sale with deposit: print on the XP-P300 and share by WhatsApp text, unchanged.
2. Receipt-history Excel export and Drive upload still work.
3. Product presets, bulk import and Sheets sync work.
4. Manager password gate works; a cashier cannot reach Reports, Assets, Loans or Backup.
5. A Reports file: expense total matches the Expenses page, P&L Difference reads 0.00.
6. Backup on device A, restore on a clean install: counts match, same report totals, old receipts unchanged.
7. A pre-feature backup restores (new boxes empty). An interrupted restore leaves data intact.
8. Upgrade test: install the new APK over an install holding real data (same signing key): old receipts load, licence valid, new features work.

---

## 9. Status and Next Steps

- Handoff phases 1 to 11 are built and tested. Phase 12 (retire the old ledger export) was already done in phase 4b.
- Open: the manual checklist above, the upgrade test, confirming the "Printiverse" launcher name and unchanged licence on a real install, merging `daily-expenses` into `main`, and updating the user manual.
- Out of scope for now: PDF export, per-product cost or margin, country-specific tax logic and capital allowances, automatic interest or amortisation, assets bought on credit, a full balance sheet, per-shop launcher names, and completing the licensing system.
