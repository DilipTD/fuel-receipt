# MeetNotes

Record a meeting, get a transcript with speaker labels, minutes, action items and an English version. Share as PDF or text.

## Build the Android APK (GitHub Actions)
1. Create a private GitHub repository and upload this folder, including `.github`.
2. Open the Actions tab, then the "Build APK" run (about 15-20 minutes).
3. Download the `MeetNotes-apk` artifact, unzip it and install the APK.

This APK is signed with the default debug key: fine for your own testing, not for the Play Store.

## Use (no API keys)
1. Record, then stop.
2. "Send recording to AI app": pick an app that accepts audio (try Gemini or ChatGPT) and paste the copied instructions.
3. Copy the reply, return here, tap "Save minutes".

Claude and DeepSeek can redo the minutes from the saved transcript.
Upload limits depend on each app and plan. The audio goes to whichever app you pick.

## iOS (next step)
Same code. Needs an Apple Developer account for installing on iPhones through TestFlight,
and a Mac or a cloud build service.
