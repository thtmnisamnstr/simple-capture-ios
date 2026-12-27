# simple-capture for iPhone and iPad: Privacy Policy

Effective date: December 23, 2026

This policy covers simple-capture for iPhone and iPad. simple-capture for Mac, Windows and Linux
has its own policy in the desktop repository's `docs/PRIVACY.md`; the App Store listing, which
both apps share, links to that one, and its "iPhone and iPad" section says the same as this
file. The app shows a summary of this text under Settings > About > Privacy Policy.

## In short

simple-capture collects no data. It has no account, no ads, no analytics, no crash reporting and
no tracking, and it never connects to the internet, so nothing you record or do in the app is
sent to the developer or to anyone else. Your recordings stay on your device unless you export,
copy or share them yourself. When you copy them to your own iPhone, iPad or Mac they go directly
over your local network, encrypted, without passing through any server, unless you turn on copying
through your own iCloud Drive.

## What the app collects

Nothing. The developer receives no recordings, files, device details, usage statistics or
personal information from the app, and does not sell or share any data. The app's privacy
manifests declare no tracking and no collected data, and the App Store privacy label is "Data
Not Collected".

## What stays on your device

- **Projects.** Each recording or imported clip is a project folder in the app's Documents
  folder, with its tracks, a project file and thumbnails. The Files app shows this folder under
  On My iPhone (or On My iPad) > simple-capture.
- **Recently Deleted.** A project you delete is moved to a hidden Recently Deleted folder inside
  the app's Documents folder and removed for good 30 days later, or sooner when you delete it
  there.
- **Screen recordings in progress.** While a screen recording runs, the app's broadcast extension
  writes it to a folder that only simple-capture and its extensions can read (an App Group
  container on the device). The app moves it into a project when the recording ends.
- **Exports.** Saved where you choose: your photo library, a place you pick in Files, or the
  app's Exports folder (for your other devices). While an export runs, its file is in the app's
  own folders.
- **Your Devices.** The name you give this device, the list of devices you paired (their names, models and the random
  identifiers simple-capture made for them, and when you paired them), a random identifier for
  this device, and the keys that encrypt the link between your devices. The keys are kept in
  the iOS Keychain on this device only; they are not synced to iCloud Keychain and are not in
  backups that can be restored to another device.
- **Recordings for a Mac.** When you use Record for This Mac, the phone's camera and microphone
  files for that recording are kept in the app's folders until the Mac has collected them, and
  deleted 7 days after that.
- **New recordings waiting for a device.** When you choose a device under Your Devices › New
  Recordings, a copy of each new recording waits in the app's own folder until it was sent, you
  delete the recording, or you turn this off.
- **Remote notes.** Notes you type on the Remote screen are kept on this device, per Mac, and are
  never sent to the Mac.
- **Settings.** Your recording defaults, export settings and presets, and editor preferences,
  stored in the app's own settings on the device.
- **Spotlight.** The title, date, length and poster image of each project are added to the
  search index on this device, so you can find a project from Spotlight. iOS keeps this index on
  the device; the app rebuilds it whenever the Library refreshes, so a deleted project drops out.

## iCloud

Some versions of simple-capture can copy projects between your devices through your own iCloud
Drive. It is off until you turn it on, and versions without it do not show it. When it is on:

- Only the projects you choose are copied, each with its title, length and date, the name of the
  device it came from and a random identifier that simple-capture made for that device.
- Apple stores the copies in your iCloud account, under Apple's privacy policy, and they count
  toward your storage. The developer has no access to them. iOS sends and fetches them; the app
  itself still connects only to your own devices.
- A copy is deleted from iCloud when one of your devices adds it to its Library, when you remove it,
  or after 30 days, the next time the device that made it opens simple-capture with iCloud on.
  Turning iCloud off deletes nothing, so remove the copies first if you no longer want them there.

## Backups

iOS includes the app's documents, and so your recordings, in your device backups: iCloud Backup
when it is on, and backups you make with a computer. Apple handles iCloud Backup under its own
privacy policy. You can leave the app out of iCloud Backup in the Settings app under your name >
iCloud > Storage > Backups. Unfinished copies arriving from another device are left out of
backups.

## Permissions and why they are used

iOS asks before the app can use each of these, and only when you use the feature that needs it.
You can turn any of them off at any time in the Settings app.

- **Screen recording**: iOS's own Screen Broadcast sheet asks you to start every screen
  recording; simple-capture can never start one by itself. While it runs, iOS shows that the
  screen is being recorded. The broadcast extension writes the screen, your microphone and the
  sound of your apps only to files on the device; it streams nothing anywhere.
- **Camera**: to record video when you record with a camera, add yourself to a project, record
  a camera take in the editor, or record for your Mac as its camera.
- **Microphone**: to record your voice with a recording, and to record for your Mac as its
  microphone when you choose Record for This Mac. When the microphone is switched off there, the
  camera records without sound.
- **Photos (add only)**: to save an export to your photo library. The app cannot see your
  photos. Importing a clip uses the system photo picker, which gives the app only the clip you
  pick and needs no permission.
- **Local network**: only for Your Devices: to find your paired iPhones, iPads and Macs nearby,
  copy projects and videos with them, use your phone as a remote for your Mac's recorder, and
  record for your Mac.
- **Notifications**: so the app can tell you "Screen recording saved" when you stop a recording
  from another app. These notifications are made on the device; nothing is sent from a server.

The app uses the cameras to show you the picture before you record, and records only after you start.
What it records is written to files on your device and processed only there (the preview pictures for
your Mac, below, are the one thing sent while recording): drawing waveforms, finding silences, making captions and encoding exports
all happen on the device.

## Captions

Captions are made on your device by iOS's own speech recognition: the app hands it the sound of
one track of your recording, and the words come back to the project folder. Your audio is never
sent anywhere. Recognition needs a speech model for the language you choose; when it is not on
your device yet, iOS downloads one from Apple, and only after you tap "Download from Apple" in
the Captions panel. That download is made by iOS, under Apple's privacy policy, and carries no
recording. A transcript of the speech is kept in the project's `thumbs` folder so captions can
be placed again after you edit; it is deleted with the project. If you choose a language under
"Caption new recordings", which is off at first, each new recording is captioned this way on your
device; choosing a language marked "download from Apple" downloads its model then.

## Text to speech

The voice that reads your text is part of the app and runs on your device. The text and the sound
are never sent anywhere. Both are kept in the recording's project, so that you can change the text
later; they are deleted with the project.

## Your Devices and the local network

simple-capture never connects to the internet: no servers, no update checks, no crash reporting
and no remote settings. The only connections it makes are to your own devices on your local
network, through Your Devices, and only while simple-capture is open (or finishing a copy) and you have turned on
sharing there or started a copy, the Remote or Record for This Mac. While you record for a Mac,
the connection to that Mac stays open until the recording ends, even if the phone locks.

- **Pairing.** You pair two devices once by typing a short code that one of them shows (or by
  sending that code to your other device with AirDrop). The two devices then agree on a key that
  only they know. A code works once and for a few minutes. It is not kept: the small file made for
  AirDrop is deleted when you close the screen that shows the code.
- **Finding each other.** While sharing is on, the app announces itself on your local network
  with Bonjour (`_simplecapture._tcp`), under the name you give this device in Your Devices (or
  its model name, such as "iPhone", until you do), with a random identifier made by
  simple-capture. Other devices on the same network can see that
  announcement, as they can for AirPlay or printers.
- **What is sent, and to whom.** Only to a device you paired, and only what you choose or what
  that device asks for while you use it: the list of your projects and exported videos (titles,
  lengths, sizes, dates and small poster images), the projects and videos you copy, this
  device's name in Your Devices, its model and simple-capture identifier, Remote commands and the Mac recorder's
  status, and, while you record for a Mac, the recording's files and its timing.
- **Camera preview for your Mac.** While Record for This Mac is on with the camera, from the moment
  you turn it on until you turn it off, close its screen or the recording ends, the phone sends the
  Mac you chose small, low-rate pictures from the camera (a few a second, at most 320 pixels on the
  long side) so you can frame yourself in the Mac's preview. They go only to that Mac, over the
  local network, and are never stored by either device; the full recording is the phone's own file,
  sent after you stop.
- **New recordings by themselves.** Off unless you choose a device under Your Devices › New
  Recordings. Then each new recording is copied to that one device when it is nearby and
  simple-capture is open. Choosing Off or forgetting the device stops a copy under way.
- **While the phone is locked.** A copy you start on this device can go on after it locks; iOS shows
  its progress and a Stop button. Copies the app starts by itself do not.
- **Encryption.** Every connection is encrypted with TLS using the key the two devices agreed on
  when you paired, goes directly from one of your devices to the other, and passes through no
  server; the developer never receives it. Forget a device in Your Devices to delete its key.
- **AirDrop and the share sheet.** Sending a project or a video with Share… uses Apple's AirDrop
  or the app you choose, under their own privacy policies.

## Handoff, Control Center and Live Activities

- **Handoff.** While you edit a project, the app tells iOS so you can continue on your other
  device. Apple's Continuity carries the project's identifier, folder name and title, and this
  device's name and simple-capture identifier, between devices signed in to your Apple Account,
  under Apple's privacy policy. If your other device does not have the project yet, it copies it
  from this one through Your Devices, as above. You can turn Handoff off in Settings > General >
  AirPlay & Continuity.
- **Control Center, the Lock Screen and the Action button.** The Record Screen control only opens
  simple-capture; it reads whether a recording is running from the app's own folder on the
  device.
- **Live Activities and the Dynamic Island.** While a screen recording or a copy runs, the app
  shows its time or progress on the Lock Screen and in the Dynamic Island. They are updated by
  the app on the device, never by push notifications from a server.

## Apple

When you get simple-capture from the App Store, Apple handles the download under Apple's own
privacy policy. The developer sees only the anonymous, aggregate reports that Apple gives every
developer. If you have chosen to share analytics with app developers in Settings > Privacy &
Security > Analytics & Improvements, Apple may also share anonymous crash reports for
simple-capture with the developer. You control that setting.

## Sharing your recordings

Recordings leave your device only when you send them yourself, by saving an export to Photos or
Files, sharing it, or copying it to one of your devices, or when you chose one of your devices for
new recordings. A service you send it with handles it
under its own privacy policy.

## Children

simple-capture collects no data from anyone, including children.

## Deleting your data

Delete a project from the Library; it stays in Recently Deleted for 30 days unless you delete it
there too. Forget a device in Your Devices to delete its key. Delete the app to remove
everything it saved. iOS may keep the app's Keychain keys after the app is deleted; they are of
no use without the app, and Forget All Devices deletes them. Exports you saved to Photos or Files, and
copies you made on your other devices, stay there until you delete them.

## Changes

Any change to this policy is published in this file with a new effective date. Earlier versions
are in the repository's history.

## Contact

Questions about privacy: open an issue at
<https://github.com/thtmnisamnstr/simple-capture-ios/issues>. Issues are public, so don't attach
recordings or personal information.
