# App Store Connect: App Privacy answers for Hora

App Store Connect → Hora → App Privacy. Apple's definition: data is *collected* when it is
"transmitted off the device in a way that allows you and/or your third-party partners to
access it" for longer than needed to serve the request in real time; data processed only on
the device is not collected. Checked against the code as of this commit (no networking code,
no third-party SDKs).

## Privacy Policy URL

Where `docs/privacy-policy.html` is hosted (also set `HORA_PRIVACY_URL` in `project.yml`).

## Data collection

**"Do you or your third-party partners collect data from this app?" → No, we do not collect
data from this app.** The label then reads **Data Not Collected**.

Per data type, why it is not collected:

| Data type (Apple's list) | Answer | Why |
|---|---|---|
| Contact Info (name, email, phone, address) | Not collected | No accounts, no sign-in, no forms that send anything. |
| Health & Fitness | Not collected | Focus sessions are not health data and stay on the device or in the user's private iCloud. |
| Financial Info / Payment Info | Not collected | Hora is free with no in-app purchases; nothing financial is handled. |
| Location (precise or coarse) | Not collected | One reading at a time, matched to places on the device; places sync only to the user's own private CloudKit database, which we cannot access. |
| Sensitive Info | Not collected | Nothing of the kind is handled. |
| Contacts | Not collected | Contacts are never accessed. |
| User Content (audio, other user content) | Not collected | Dictation is on-device only (`requiresOnDeviceRecognition`), audio is not stored; labels and notes stay on the device or in the user's private iCloud. |
| Browsing / Search History | Not collected | No browsing or search. |
| Identifiers (user ID, device ID) | Not collected | No accounts, no IDFA/IDFV use, no server to receive one. |
| Purchases (purchase history) | Not collected | No in-app purchases; StoreKit is used only for the rating prompt. |
| Usage Data (product interaction, advertising) | Not collected | No analytics; insights are computed on the device and never sent. |
| Diagnostics (crash, performance) | Not collected | No crash or analytics SDK. Crash reports users choose to share with developers through Apple are Apple's (App Analytics), not collected by the app. |
| Surroundings / Body | Not collected | Not used. |
| Other Data | Not collected | Nothing leaves the device for us. |

## Tracking

**"Do you or your third-party partners use data for tracking?" → No.** No advertising, no
data brokers, no linking with other companies' data; `NSPrivacyTracking` is `false` in both
privacy manifests and there are no tracking domains.

## Notes for review

- iCloud sync (off by default) uses SwiftData's CloudKit mirroring into the user's **private**
  database; the developer has no access to private databases, so it is not collection.
- Calendar events Hora writes go into the user's own calendar store; if that calendar is an
  online account, its provider syncs it, not Hora.
- If analytics, crash reporting, a server, accounts or any third-party SDK is ever added,
  these answers and `PrivacyInfo.xcprivacy` must be revisited before release.
