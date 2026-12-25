# CloseGram

Instagram for the people you actually know. No Reels, no Explore rabbit hole, no suggested posts, no ads.

CloseGram is a small, open-source iPhone app that opens Instagram's website inside a clean wrapper and strips out the parts built to keep you scrolling. You keep your friends' posts, stories if you want them, and your DMs.

Everything runs on your phone. There is no server, no account and no tracking. See the [privacy policy](PRIVACY.md).

## What it does

Every feature is a switch in Settings (the small tab on the right edge of the screen). Changes apply when you close Settings.

**Tabs**
- **A real bar at the bottom**: Home, Search, Messages and Profile. A Reels tab appears if you turn off "Block the Reels tab".
- **Every tab stays open.** Switching is instant, and each tab is where you left it, your place in the feed included. Messages loads quietly in the background, so it is ready when you tap it.
- **Tap the tab you're on** to go back to its first page, then to the top, then to refresh.
- **No "Use the app" prompts.** App Store links are ignored too.

**Feed**
- **Following only, newest first.** Opens Instagram's Following view instead of the algorithmic feed.
- **Hide suggested posts and ads.**
- **Hide reels in the feed**, and **block the Reels tab.** A reel a friend sends you still plays, as one video with nothing to swipe to.
- **Hide the Explore grid.** Search still works.
- **Stop the feed** after 10, 20, 30 or 50 posts, or **at posts you've already seen**, with a "you're caught up" message.
- **Hide likes and counts**, and **hide the stories bar.**

**Messages**
- **Messages only.** Hides the feed, Explore and profiles, and opens straight to your inbox.
- **Quiet hours.** Switches to messages only between the times you pick, such as 10 pm to 7 am.

**Opening the app**
- **Pause before opening.** Asks what you're here for, and waits 5 seconds.
- **Daily limit.** After your limit, a "done for today" screen. You can get more time by typing a sentence or waiting a minute.
- **Face ID lock.**
- **Lock the real Instagram app** with Screen Time, so you use CloseGram instead. Unlock it for 15 minutes when you need it, for example to post, and it locks again by itself. From the second unlock of the day, it tells you how many times you've already done it and asks if you're sure.

**Your week**
- A stats screen (Settings → See your week): minutes per day, how often you open the app, when you open it, where you go first, and how many ads, suggested posts and reels were kept out of your way. Share it as an image if you like. The numbers never leave your phone.

**Look**
- **Grayscale**, to make the feed less pulling.

## How it works

iOS does not let one app change what another app shows, so CloseGram cannot edit the real Instagram app. Instead it loads `instagram.com` in a `WKWebView`, one per tab, and injects a script at page load that removes what you don't want and redirects certain pages. The whole blocker is one file: [`Sources/InjectedScript.swift`](Sources/InjectedScript.swift). The bar and tabs are native: [`TabBar.swift`](Sources/TabBar.swift) draws them, [`TabPage.swift`](Sources/TabPage.swift) is one tab's page, and [`WebModel.swift`](Sources/WebModel.swift) keeps them together.

Your login is a normal Instagram web session. Your password goes straight to Instagram, and the session cookie stays in the app's web storage on your phone. Settings, screen time and the list of posts you've seen are stored on the device only.

For it to work, delete the real Instagram app, or turn on "Lock the Instagram app" in Settings.

## Limits

- **No DM push notifications.** The website cannot send them to a web view.
- **Memory.** On iPhones with less memory, iOS may close a tab you haven't used for a while. It reloads when you open it.
- **No posting.** Post from the real Instagram app: if you locked it, unlock it for 15 minutes in Settings.
- **Instagram changes its website.** When something stops being hidden, the matching rule in `InjectedScript.swift` needs an update. The rules match on links, labels and text, never on Instagram's generated class names, so they break less often. Some text matches are English only.

## Build and install

You need a Mac with Xcode (a version that supports your iPhone's iOS), [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and an Apple ID. A free Apple ID works, but the app expires after 7 days and needs reinstalling; a paid developer account lasts a year.

```sh
git clone https://github.com/mahipaljyani/CloseGram.git
cd CloseGram
cp Config/Local.xcconfig.example Config/Local.xcconfig
# edit Config/Local.xcconfig: set your team ID and a bundle ID of your own
xcodegen generate
open CloseGram.xcodeproj
```

The Instagram app lock uses Apple's Family Controls, which needs a paid developer account. It works in your own development builds; TestFlight and App Store builds need Apple to approve "Family Controls (Distribution)" for the app and its `.lockmonitor` extension.

Then pick your iPhone in Xcode and press Run. Or, with the phone plugged in, unlocked and in Developer Mode, run `./install.sh`.

## Contributing

The most useful contributions are fixes when Instagram changes its website. Please describe what stopped working and on which page.

Debug builds include a small helper for that: JavaScript written to the app's `Documents/eval.js` runs in the tab on screen, and the result appears in `Documents/eval.out`. In the simulator, find the folder with `xcrun simctl get_app_container booted <bundle id> data`.

## Disclaimer

CloseGram is an independent project. It is not affiliated with, endorsed by or connected to Instagram or Meta. Instagram is a trademark of Meta Platforms, Inc. CloseGram shows Instagram's own website and does not use any private API. Use it with your own account, at your own risk.

## License

[MIT](LICENSE)
