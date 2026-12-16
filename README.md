# Ripple

Ripple turns a Mac trackpad into a set of controls you can feel. Pull up a radial menu, slide along the edges to adjust playback or brightness, and hold two fingers in a corner to put four app-specific commands under your other hand. The app lives in the menu bar and includes a live practice surface.

Built in Swift and SwiftUI for macOS 15 and later. Ripple has no third-party package dependencies.

![Ripple Live trackpad](Previews/Live.png)

The screenshots use sample readings. In the app the colored bars show supported hardware levels. [See an edge slider in practice](Previews/Practice.png).

## Install from source

Use a Mac with Xcode and a macOS SDK that includes Foundation Models. For permissions that carry over to future builds, choose a signing identity [before your first install](#keep-permissions-across-updates). In the project directory, run

```sh
./Scripts/install.sh
open "$HOME/Applications/Ripple.app"
```

The [launcher](Open%20Ripple.command) opens the installed copy and runs the installer if it’s missing. To start quietly at login, enable **Preferences → Background → Start at login**.

### Keep permissions across updates

Use the same bundle identifier, signing identity and installation folder each time. Ripple reuses the installed app’s signing identity automatically. For [automatic updates](#automatic-updates), enable the switch in Preferences. **To install your own checkout**, close Ripple’s windows and run

```sh
./Scripts/install.sh --restart
```

This updates an idle menu bar copy in place and checks that it restarted. It won’t force-quit Ripple or turn on a disabled login item. You can also quit Ripple yourself, run `./Scripts/install.sh` and open it again. Use `RIPPLE_INSTALL_DIR` to choose a different absolute installation folder.

For your **first signed install**, run `security find-identity -v -p codesigning` to list your local signing identities. If you have an Apple Development certificate with its private key in Keychain, copy its 40-character fingerprint into a file named `.ripple-signing-identity` in this checkout. Alternatively, pass the fingerprint or full identity name in `RIPPLE_SIGNING_IDENTITY` for the first install. If you previously built Ripple with a custom bundle ID, keep that ID in `.ripple-bundle-id`. Both files are ignored by Git. You never need to export a private key.

Without a configured or previously installed signing identity, the build uses an ad-hoc signature. macOS can request access again after each ad-hoc rebuild. **When switching to a certificate**, approve the installed copy once in Accessibility. Spotify Automation and Screen Recording are separate permissions requested only when needed. macOS controls these choices and can ask again after a reset or identity change. [Apple explains how macOS recognizes app updates](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

Before replacing a certificate-signed app, Ripple checks that each build satisfies the other’s signing requirements. It stops if the old signature is invalid, a required identity is missing, or a build would revert to ad-hoc signing. The installer never edits privacy settings.

### Automatic updates

In a certificate-signed installation, turn on **Preferences → Background → Automatic updates**. Choose **Check now** to check immediately. With automatic updates off, a manual check offers an **Update** button before installing.

Ripple checks the [latest stable GitHub release](https://github.com/Niklex21/Ripple/releases/latest) every 12 hours while running, and retries failed checks after an hour. Only releases signed with the project's dedicated update key are accepted. A push to the main branch alone never triggers an update. The check uses an ephemeral connection to GitHub with no telemetry or device profile. You can turn it off at any time before the restart begins.

Each release includes a small source archive. Ripple verifies the Ed25519 signature on the release metadata and the SHA-256 digest of the archive before extracting anything. It checks for a higher build number and builds in a private temporary directory using the installed Xcode toolchain and the existing local signing identity. Your working tree stays untouched. Ripple waits until you close its windows and finish any active gesture before restarting in the menu bar. Quit still stops Ripple. Keep Xcode and the signing identity available on the Mac. If an update fails, use **Check now** or the local installer above.

## First minute

1. Open **Ripple** from your Applications folder or choose **Open Ripple…** from the dotted circle in the menu bar. A fresh setup starts in **Practice mode**. Rest a finger on the trackpad and check that a dot follows it. The strength meter estimates contact size.
2. Put **two fingers** side by side at the bottom center. Pull them straight up together until the tick. Lift one and move the remaining finger toward an icon, or keep both down and steer together. Lift to choose. Slide down into the wide Cancel wedge or return to the center to cancel. A single finger moving up from the bottom center moves the pointer normally.
3. Click a wedge in **Radial menu**. Use the arrow beside any direction to assign a command or swap two positions. **Try menu** opens a harmless preview. **Play demo** shows the finger movement.
4. Choose **Enable** when you want gestures in other apps. Allow Ripple under **System Settings → Privacy & Security → Accessibility** if prompted. Switch to another app to use the controls. Gestures inside Ripple remain practice gestures. The explicit **Draw** and **Capture** buttons open the actual tools.
5. Close the window to leave Ripple in the menu bar. Click the dotted circle to reopen it, pause gestures or quit. **Esc** cancels a gesture or closes an overlay. Use **Pause** to stop global gestures and keyboard shortcuts.

[Preferences](Previews/Preferences.png) shows the background service, permissions and gesture settings. **Preferences → Feel → Keep pointer still** is on by default. Ripple records the starting position in memory at touch-down. An enabled edge reserves movement immediately. Slide parallel to it to start the control. Moving inward instead releases the pointer. After the slider activates, moving inward switches to quarter-speed adjustments while the pointer stays anchored. Normal pointing, click-drag selection, drawing and the clickable wheel keep using the pointer. Turning the switch off restores pointer motion during gestures. **Restore defaults** clears custom profiles and returns Ripple to practice.

## Background operation

The recommended location is `~/Applications/Ripple.app`. **Preferences → Background** shows the login service state. Ripple starts in the menu bar without taking focus or opening a settings window. It retries when the trackpad or Accessibility becomes available, and resumes after wake.

- **Close** leaves gestures running in the menu bar.
- **Pause Gestures** releases held actions, disables global controls and keeps your choice through login. Open Ripple to practice while paused.
- **Quit Ripple** exits normally until you reopen it or sign in again. macOS can restart the registered copy after an unexpected exit.
- **Manage…** opens **System Settings → General → Login Items & Extensions**. Turn off Ripple there to stop automatic startup. The app respects that choice.
- If the menu says **Needs Accessibility**, go to **System Settings → Privacy & Security → Accessibility**. Enable the installed copy. If needed, click **+**, press **⌘⇧G**, and enter `~/Applications/Ripple.app`. An older build in the project folder may have its own permission entry. After approval, Ripple checks again automatically.

The app bundles one per-user launch agent registered with macOS Service Management. It runs only in a graphical login session. There is no separate watchdog process or administrator service. The local status check reports the installed version, the running app’s readiness and the saved choice separately.

```sh
"$HOME/Applications/Ripple.app/Contents/MacOS/Ripple" --login status
```

The same command accepts `enable` and `disable` in place of `status`. Use the installed copy for these commands.

### Check an edge slide

1. Open **Live trackpad** in Ripple. Test one finger along the left or right edge. The preview should change while the pointer stays put. Practice does not change brightness or volume.
2. Lift and move normally from the middle. The pointer should immediately track the new touch.
3. Run the status command above. **Slider check** reports the latest slide in this Ripple session. `HID` means the early hardware movement filter is active. `decoupled` means macOS also accepted temporary pointer disconnection. The filter and position correction still work independently when macOS does not allow disconnection. Check for `stable samples` and `at anchor on lift`. `drift corrected` means some position samples required correction.

The motion filter runs separately from the UI and system controls. The app releases it on lift, cancellation, an input interruption, Pause, sleep or a change of application. A separate 550 ms timeout reconnects a held pointer if the gesture stops receiving updates. The check stores only the latest diagnostic flags for the running process, without screen coordinates or a gesture history.

## The wheel

![The radial menu editor](Previews/Wheel.png)

The default wheel starts at the top with **Frame**. Clockwise from there are **Ink**, **Tile right**, **Paste**, **Switch back**, **Copy**, **Tile left** and **Find**. Use one quick motion once the positions feel familiar. The clickable version also accepts the number keys 1–8 clockwise from the top, and the center cancels.

Use **App profiles** for browsers, Finder, editors and music apps, or choose **Add app** for your own layout. An exact app profile takes priority. Built-in profiles can share the same middle tap, dial and edges while keeping independent menus and thumb commands. A profile can disable specific gestures or pause all of them. The switch at the top of each gesture page applies to every app.

A wheel slot can also open an application, replay a recorded key combination, or run an existing Apple Shortcut by name. Only assign Shortcuts you intend to run. If an app uses different keys or a different keyboard layout, record its actual combination.

The optional **Selected text** wheel checks the selection length in supported controls. It can copy, translate, find, summarize or rewrite selected text. Translation uses macOS. Summarize and rewrite require an available Apple Intelligence on-device model on macOS 26 or later. Results open for review. They do not replace the original text.

## Scrub playback

![Scrubbing preview with a signed time offset](Previews/Scrubbing.png)

Drag one finger along the top edge. Move **right to skip ahead** or **left to rewind**. Reverse without lifting. Drift inward for quarter-speed adjustment. At normal sensitivity, the entire width represents about two minutes of travel in players that expose time. Use **[Edge sliders](Previews/Edges.png) → Try scrubbing** to practice without touching playback.

**Double-tap the playback edge** to control media. The middle plays or pauses. The leftmost 18% goes to the previous item and the rightmost 18% goes to the next. On a vertical edge, the bottom goes back and the top goes forward. Both taps must land in the same zone. Turn this off under **Edge sliders → Double-tap for playback**.

Ripple targets a focused YouTube video or the foreground Spotify app with existing Automation access. Other players use your Mac’s media keys. The player decides what previous and next do. On YouTube, [previous requires a playlist](https://support.google.com/youtube/answer/7631406?hl=en).

- **YouTube** works from the current watch tab in Ardia, Safari, Chrome and other recognized browsers. Ripple checks the focused page, avoids search and comments, and uses [YouTube’s playback shortcuts](https://support.google.com/youtube/answer/7631406?hl=en) in ten-second steps, or five seconds on a focused timeline. A signed time shows the requested change when the player does not expose a position. Ads and non-seekable streams may ignore commands.
- **Spotify for Mac** can set the playhead directly. On the first drag in Spotify, allow macOS Automation access, then drag again. The player must have a current track. For an already playing song in another app, enable **Edge sliders → Spotify in the background**. This is off by default. Ripple never opens Spotify to perform a gesture.
- **Spotify web** uses the active tab’s playback slider when available. If the web player ignores a write, Ripple can use the [Spotify seek shortcuts](https://community.spotify.com/forum/en/discussion/5587638/use-the-keyboard-arrow-keys-as-a-shortcut-to-skip-audio-forwards-backwards) while that page has focus. Other websites need an identifiable, writable media timeline. Apple Music, QuickTime, TV, VLC, IINA and mpv use player-specific commands with timing determined by the app.

## Thumb controls

![Finder thumb commands with Enclosing folder highlighted](Previews/Thumb.png)

Hold two fingers together in the lower-left corner until the controls appear. Tap the left or right half with a third finger. A supported haptic trackpad clicks when the finger lands. Lift to tap, glide horizontally to repeat navigation, or swipe vertically. Keep both corner fingers down to issue another command. Lift either to exit.

| Active app | Tap left | Tap right | Swipe up | Swipe down |
| --- | --- | --- | --- | --- |
| Ardia, Safari, Chrome and other browsers | Previous tab | Next tab | Reopen tab | Close tab |
| Finder | Back | Forward | Enclosing folder | Quick Look |
| VS Code, Cursor, Xcode and Zed | Previous tab | Next tab | Commands | Find |
| Spotify and Apple Music | Rewind | Skip ahead | Play or pause | Music search |
| Default | Tile left | Tile right | Fill | Restore |

Choose the profile at the top of **Thumb controls** to change any command. **Allow downward swipe** can disable the fourth action. Closing the last tab can close its window. The **Haptic feedback** switch applies across gestures.

## Gesture guide

The default hold is 320 ms. Left and right are from your perspective, with the top edge nearest the keyboard.

| Control | How to use it |
| --- | --- |
| **Radial menu** | Pull two fingers straight up about one sixth of the trackpad height from bottom center. Steer with one or both fingers. Lift to choose. The wide lower wedge, center and third finger cancel. |
| **Thumb controls** | Hold two fingers in the lower left. Use a third finger for the four [app commands](#thumb-controls) above. |
| **Edge sliders** | The left edge controls display brightness from 0 to 100%. Slide up to brighten again from zero. The right controls volume, the top scrubs playback and the bottom controls keyboard lighting. Reassign any edge in settings. **Double-tap the middle of the volume edge** to mute the output, then repeat to unmute at the same level. The toggle follows the volume assignment. |
| **Peek** | Hold one fingertip in the lower right corner and another nearby at any angle to preview the window behind this one. Keep them within about a third of the trackpad’s height of each other. Lift either finger to return or physically click to switch. Large previews are centered and fit within 80% of the screen. Adjust **Maximum preview size** from 70% to 100% in Peek. Smaller windows keep their native pixel size. The caption appears when space permits. You can reverse the thumb and Peek corners. |
| **Window throw** | Point at a blank area of a resizable front window’s title bar. Swipe two fingers sideways to tile, flick farther and faster toward another display to send it there, pinch to minimize or spread to fill. Pause on a tile to pair with a recent app, then slide to adjust the split. Lift to apply. Add **Restore** to the wheel to return a resized window to its saved frame. |
| **Precision dial** | Hold Option and rotate two fingers. The [numbered dial](Previews/Dial.png) shows a percentage for volume and lighting. Other controls show rotation in degrees and the requested change in the center. Widen the span for smaller steps. Default is volume. You can choose zoom, brush size, tabs, media, scrolling or supported numeric controls under the pointer. |
| **Frame capture** | Open **Frame** from the wheel or menu bar. Place two fingers at opposite corners, then lift both. Swipe with one finger or press an arrow key. Left copies the image, up recognizes and copies text, right pins a reference, and down creates an unsent Codex draft. You can also drag a rectangle and click an action. |
| **Push to talk** | Start muted. Enable temporary unmute in your meeting app, keep its meeting window in front, and hold two fingers near the top center. Lift to release. Zoom and Teams are enabled, Google Meet is opt-in. A one-finger hold is available. Always verify the call app’s microphone indicator. |
| **Instant hush** | Hold two fingers at upper left to reduce the output to 15% of its current level. Lift either finger to restore it. A manual volume change during the hold takes priority. |
| **Middle click** | Tap with three fingers. To drag in a compatible canvas or 3D app, hold all three still until the tick and then move together. Lift to release. Dragging can be turned off. |
| **Presentation ink** | Choose **Ink** and click-drag over the display. Pressure changes the stroke width on Force Touch hardware. Use the palette for color, width, undo, clear and toolbar position. Marks fade after four seconds by default. Set fade to zero to keep them. ⌘Z undoes, Delete clears and Esc finishes. Share the entire display to include the overlay in a presentation. |

With global shortcuts enabled, hold **Control + Option + Command** and press **Space** for the wheel, **F** for Frame, **D** for drawing or **P** to pause. Resume from the menu bar. Global shortcuts stop listening while paused.

## Frame and Still

With Still installed in Applications, [select an area in Frame](Previews/Frame.png) and choose **Save to Still** or press **⌘S**. Ripple sends only the cropped PNG to Still’s normal searchable history. Your clipboard stays untouched. Still controls whether its shelf appears automatically. Use Still’s own private capture mode for anything you want to keep out of history.

Right swipe and → still pin the image by default. Turn on **Frame capture → Swipe right to save to Still** to change both. Pin remains available as a button and with **P**. To open the shelf from the wheel, assign **Still shelf** to a radial menu slot. Opening the shelf or using Peek never saves a screenshot.

Ripple removes its temporary transfer file after a minute and checks for expired transfers on launch. If it cannot reach Still, Ripple pins the crop for recovery. A successful handoff means macOS delivered the request. Still reports any subsequent library errors.

## Privacy and compatibility

- Accessibility enables input filtering, app shortcuts and window management. The event filter tracks timing to reject accidental gestures after typing. It does not save typed text. Only the shortcut combinations you intentionally record are saved.
- Playback gestures inspect the focused browser document and relevant controls locally. Ripple discards the page and player references after the gesture. No browsing history, track names, account credentials or extension are needed. Spotify Automation access can be managed under **Privacy & Security → Automation**.
- Screen Recording is optional. It is required for Frame and Peek images. Without it Peek shows an app icon. Ripple requests a single local image only when you use one of those features. Protected windows may appear blank. Frame excludes Ripple’s own windows.
- Text recognition runs locally using Vision. If the clipboard changes during recognition, Ripple offers a separate **Copy text** button. A Codex draft stays in its own window until you copy or save it as an RTFD document containing the note and the image. It is never sent automatically.
- Push to talk holds a call app’s shortcut. Ripple does not open the microphone, detect whether a call is muted or override meeting policies. Shortcut support varies by app version, language, settings and focus.
- Raw touch tracking, display brightness and keyboard backlight use dynamically loaded private macOS interfaces. The build script signs the app locally. A macOS update can affect these interfaces. The app uses the system’s default compatible trackpad. Brightness targets the built-in display when available. Audio adjustment needs a software-controllable output. Double-tap mute requires a writable system mute switch.
- If the Live view shows no contacts, use **Preferences → Reconnect**, then reopen Ripple if necessary. If a three-finger tap opens Look Up, select Force Click for Look Up in macOS Trackpad settings. If another gesture overlaps a system gesture, change its modifier, disable it or pause that app’s profile.
- Grant access to the installed copy. For rebuilds, follow [Keep permissions across updates](#keep-permissions-across-updates).

## Local development

Open `Package.swift` in Xcode or use the installed Swift toolchain with a recent macOS SDK that includes Foundation Models. The deployment target is macOS 15. Local builds target the current Mac.

```sh
./Scripts/build.sh
./Scripts/verify.sh
```

The build script creates the icon, builds the release executable and verifies the signed application in `dist/Ripple.app`. Both commands leave the installation alone. Use `./Scripts/verify.sh --staged` to keep `dist` unchanged as well.

The verification script runs the test suite, sends input only to Ripple’s hidden views, replays all eleven features in practice and renders light and dark screenshots under `.build/previews`. It does not take a desktop screenshot, install an event tap, change audio levels or post system input. The Apple Event test sends commands only to a simulated player in its own process. For certificate-signed builds the script also checks a changed, re-signed copy and verifies that an ad-hoc replacement is rejected.

For a separate one-second read-only hardware check, run `dist/Ripple.app/Contents/MacOS/Ripple --probe`. It reports counts and device availability without recording contact locations. A zero count during an idle second does not establish whether actual touches work. Accessibility reported from a terminal process may differ from the Finder-launched app.

### Preparing a release

Increase the three-part version and build number in `Resources/Info.plist`, run `./Scripts/verify.sh --staged`, and commit and push the reviewed changes. On the release Mac, run `./Scripts/prepare-update.sh` from a clean checkout. The command packages only tracked source files, signs the metadata using the dedicated key in Keychain, and prints the output folder. Publish both `ripple-update.json` and `Ripple-source.zip` together as assets of the latest stable GitHub release tagged `vX.Y.Z` at that commit. Keep the Apple Development signature and the release private key off GitHub.

Forks should change the repository URL in `UpdateRelease.swift`, update the tests, and use their own signing key. For a new channel remove the inherited `RippleUpdatePublicKey` from the source plist, change the Keychain service in `Scripts/Release.swift`, run `xcrun swift Scripts/Release.swift --initialize` once and embed its public output as `RippleUpdatePublicKey` before the first build. Installed clients reject a change of public key. They need a manual update to change channels.

### What the tests cover

The suite checks gesture recognition, app mappings, saved-setting migration, playback reversal and cancellation, Spotify position units, double-tap timing, pointer anchoring, zero brightness, temporary volume restoration, window positioning, saved draft contents and drawing. The visual checks exercise the practice input route and render 31 views in each appearance.

Run `./Scripts/verify-restart.sh` on a signing Mac to exercise a self-update in a disposable, windowless test app. It checks that the second process actually starts. It leaves the real app and login service alone.

Live permission prompts, physical haptic feel, third-party player behavior and peripheral compatibility need on-device checks. For a live update check, compare `--login status` before and after a signed install. Look for the new build number and a new process ID with the same gesture readiness and login setting.
