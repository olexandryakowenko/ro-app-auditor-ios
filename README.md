# RO-APP Auditor for iOS

<img src="ROAppAuditor/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" height="96" alt="RO-APP Auditor app icon">

Review cash flow, inspect individual transactions and export PDF reports on iPhone or iPad. The SwiftUI app reads RO App data through the Public API v2 or imports local files. It makes no changes to the source records in RO App.

**Version 1.7 · Build 10 · iOS 17+**

RO-APP Auditor is in use at an auto repair shop. Feedback from the accountant guides the next round of changes. This repository contains the iOS companion.

## Build and run

1. Open [ROAppAuditor.xcodeproj](ROAppAuditor.xcodeproj) in Xcode 16 or newer on macOS. Swift Package Manager resolves [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) in the range `>= 0.9.21, < 0.10.0`.
2. Choose the `ROAppAuditor` target and an iPhone or iPad simulator running iOS 17 or later. For a physical device, select your team under **Signing & Capabilities**.
3. Run the app. To explore it without an API key, use the small CSV example below in a fresh simulator.

The repository contains source code. To update an existing installation, keep the same bundle identifier and signing team. TestFlight and App Store distribution require App Store Connect configuration.

## Try a report without an API key

> **A successful import replaces the local transaction list.** Use a separate test installation for this example. To combine files, select them in one import. If several rows share an ID, the last one processed wins.

Save the following fictional transactions as a UTF-8 file named `demo.csv` and make it available in Files.

```csv
id,date,type,amount,currency,category,document
demo-1,2026-12-14,income,5000,UAH,Deposit,DEMO-01
demo-2,2026-12-15,income,7000,UAH,Final payment,DEMO-01
demo-3,2026-12-16,expense,3000,UAH,Parts,DEMO-02
demo-4,2026-12-17,transfer,2000,UAH,Between accounts,DEMO-03
```

1. Open **Налаштування → Імпортувати CSV або ZIP** and select `demo.csv`.
2. In **Операції**, check that `demo-4` appears as a transfer. In **Звіти**, choose **Місяць**, December 2026 and UAH.
3. Expect **12,000 UAH received**, **3,000 UAH spent** and **9,000 UAH net cash flow**. Moving 2,000 UAH between accounts contributes zero to the net amount. Choose **Сформувати PDF-звіт** to share the report.

The CSV importer accepts comma or semicolon delimiters, quoted multiline fields and localized amounts. Include an explicit `type`. The importer checks for transfer wording in the type, category and note first. It then treats unrecognized directions as expenses, even if the amount is positive. It counts and skips rows with an invalid date or a missing, invalid or zero amount.

For ZIP import, use an RO App snapshot containing `combined_json/finance_transactions.json`. The app reads the finance register and selected reference data. CSV parsing, ZIP import and JSON decoding run off the UI thread.

## Sync from RO App

In **Налаштування**, enter an authorized RO App Public API v2 key and tap **Зберегти ключ у Keychain**. Choose the action that matches your task.

| Task | Start | Resume after interruption |
| --- | --- | --- |
| Review transactions, accounts, cash flow categories and employees | Оновити фінанси | Продовжити оновлення фінансів |
| Download additional catalogs and document details | Завантажити повний архів API | Продовжити повний архів |

Each mode keeps its own checkpoint. Resume the same mode to reuse downloaded pages. A routine update skips the large catalogs and document details, so a full archive is unnecessary for an ordinary finance review.

**Why a download can pause.** The [API client](ROAppAuditor/ROAppAPIClient.swift) spaces request starts at least 0.4 seconds apart. It allows up to five attempts per request for transient failures. For HTTP 429 and 5xx responses, it uses a numeric `Retry-After` value or an increasing delay. Total time depends on the number of pages and retries. Check the sync result and the dates covered before relying on a report.

## Review and privacy

- The [import and audit logic](ROAppAuditor/AuditModels.swift) uses transfer flags, account identifiers and transaction text where available. Check ambiguous descriptions against the source document before treating a record as an internal transfer.
- **Сигнали** prioritizes records for manual review. A missing document link or a possible duplicate is a reason to investigate. Confirm the issue against the original records.
- The app stores the key in the device Keychain and sends it as a bearer token to `api.roapp.io` for API requests. The app saves its working data in Application Support and API snapshots in Documents. Keep API keys, customer details, exports and unredacted screenshots out of commits and issue reports.

## Related APEX AutoLab projects

- [Service OS CRM demo](https://github.com/olexandryakowenko/apex-autolab-crm-demo) demonstrates the proposed workshop management interface. Financial review is planned as a future module.
- [APEX AutoLab Reception](https://github.com/olexandryakowenko/apex_autolab_backend) is a separate local vehicle intake prototype. Neither project is required to run this app.
