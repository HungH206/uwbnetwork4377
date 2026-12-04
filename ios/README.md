# UWB Proximity Tracker for iPhone

Open `ios/UWBTracker.xcodeproj` in Xcode on a Mac. Select the UWBTracker target,
choose your signing team, and set a team-specific bundle identifier if required.
Run the UWBTracker scheme on a UWB-capable iPhone with iOS 16 or later.

For a simulator build that checks compilation and project settings, run from the repository root.

```sh
xcodebuild -project ios/UWBTracker.xcodeproj -scheme UWBTracker \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath ios/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

## Accessory setup

Use a DWM3001CDK running Qorvo's Apple Nearby Interaction firmware that advertises
the Qorvo NI BLE service. Qorvo distributes the firmware under Evaluation Tools
on the [DWM3001CDK product page](https://www.qorvo.com/products/p/DWM3001CDK#evaluation-tools).
Use a separate board to keep both setups available, or preserve the board's
current firmware and configuration so you can restore the Android setup later.

The iPhone app scans for the board, exchanges ranging configuration over BLE,
and runs a foreground Apple Nearby Interaction session. The Android app uses
FiRa session parameters and advertises its UWB address on BLE service `4377`.
The iPhone app requires the Qorvo NI handshake. The Android board configuration,
manual role selection, and Android-to-iPhone ranging are outside that workflow.

## Device check

1. Power on the Nearby Interaction board, open the app, and tap **Scan for Accessories**.
2. Grant Bluetooth access, select the discovered board, and allow Nearby Interaction.
3. Move the iPhone relative to the board and confirm that distance, zone, and history update.
   Direction appears when iOS supplies it.
4. Tap **Stop** and check that readings clear and the board can be found again.
   Repeat with the board powered off during ranging to check disconnect recovery.

The simulator can open the interface. Live UWB ranging requires the physical iPhone and board.
