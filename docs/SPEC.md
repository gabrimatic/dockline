# Dockline specification

Single source of truth. README.md and docs/PLATFORM.md describe what ships; this file states what must be true.

## Product

Window previews for the macOS Dock and a window switcher, in Liquid Glass. Free, never writes a picture to disk. A Dock panel never takes focus from the app in use; the switcher takes the keyboard only while it is open.

## Platform and quality bar

- macOS 26 or later, Apple silicon, Swift 6, built with `build.sh`.
- IBM Plex Sans on every surface the app draws itself. Ink, ice and accent only (docs/DESIGN.md).
- Light and dark. Reduce Motion: a short fade. Reduce Transparency: solid surfaces. Increase Contrast: a visible border. VoiceOver reads every card and control.
- Idle CPU near 0%. At rest the only timer is the 6-second picture check in rule 5. One instance.
- Windows, permissions, menus, login item, launch and icon code live in Sources/Kit, the same files in every app of this family.
- Input is untrusted, every failure fails closed, and nothing secret is captured.

## Windows

1. An app's windows come from Accessibility: standard windows, and titled dialogs for an app that has no standard window. Smaller than 120 points on a side does not count.
2. A window is parked when the window server's width is under 70% of Accessibility's. That is Stage Manager's strip.
3. A titled window at least 200 by 150 that Accessibility does not list and that belongs to a Space is on another Space. Its card says so and has no window controls, and a click brings exactly that window forward. A background tab of a tabbed window belongs to no Space and is not shown.

## The sharp copy

4. A window's picture is taken at full size, never while parked, minimized or on another Space, so a good picture is never replaced by a worse one.
5. Taken 650 ms after a window comes to the front, and every 6 seconds while it is in front and input arrived in the last 20 seconds. Never while the display sleeps, the screen is locked or another user is in front, each of which ends on its own.
6. HEIC in memory, which keeps a window's transparent corners. Longest side 1000 pixels, 24 MB in all, oldest used dropped first. A closed window's picture is dropped. Nothing reaches the disk.
7. Keychain Access, Passwords, 1Password and Bitwarden are never captured.

## Dock previews

8. The Dock's selected-children notification says which icon the pointer is on. Hover needs no input monitoring. Dockline follows the Dock through a restart.
9. The panel appears after the chosen delay (50, 180 or 450 ms), moves to a neighboring icon after 130 ms, and stays for as long as the pointer is on it, with 320 ms to cross from the icon. Passing an app that is not running does not close it.
10. It sits on the Dock's inner side (read from the Dock's own setting), centered on the icon, fully on screen, sized after layout, and covers the Dock's name label. It follows a magnified icon until it rests, glides from one icon to the next, and fades out when it goes. It takes no focus. Cards wrap to the screen's width, follow each window's shape, and shrink together until all of them fit. A refresh never moves the panel.
11. A card with no picture shows the app's icon and the window's title. It is never empty and never a stretched thumbnail.
12. Click brings that one window forward and closes the panel; the app's other windows stay where they are. Hover shows Close, Minimize (Restore for a minimized window) and Full Screen. The header has the number of windows, Hide and Quit. An app with no windows offers Open.
13. Windows on screen refresh every 800 ms while their cards are up and input arrived in the last 20 seconds. A window that is gone is not asked again. A click anywhere else, or the app quitting, closes the panel.

## Switcher

14. Option-Tab is a system hot key. Option-Shift-Tab goes back. Every window of every app with a Dock icon, most recently used first, in a panel centered on the screen under the pointer, with cards at 80% of the preview size, smaller when there are many. Apps are asked for their windows side by side, so a busy one holds up only itself. A window on screen with no picture yet gets one while the panel is up.
15. Letting go of Option switches. A press released at once goes to the previous window. Left and Right move, Up and Down move to the nearest card a row away, Return chooses, Esc or a click elsewhere cancels, and a click chooses. Pointing at a card selects it once the pointer has moved. W closes the selected window, M minimizes it, H hides its app and Q quits it; the panel stays open, keeps its order and selects the neighbor. Hover shows Close, Minimize and Full Screen.

## Settings and system

16. Settings has Dock Previews, Window Switcher, General, Permissions and About, and opens on the pane it was left on. Dock Previews: a live drawing, on or off, Size (Small 140, Medium 190, Large 250 points; default Medium), Appear (Instant, Quick, Relaxed; default Quick). Window Switcher: on or off, and its keys. General: Pause, Launch at login, menu bar icon. Permissions: rule 21. About: version, tagline, links and a "Using Dockline" section.
17. App Intents: Pause or Resume Dockline, Toggle Dockline. A Control Center control and a Focus filter. Pause, from anywhere, stops previews, the switcher and picture taking. So does a missing Accessibility permission.
18. Dockline changes no system setting. It acts on another app or its windows only when you use a card, the panel's header or the switcher.
19. While one of its windows is open, Dockline is a regular app: Dock icon, menu bar, Command-Tab, and the window comes to the front with the keyboard, whatever was in front. When the last window closes it goes back to the menu bar alone, and the app used before comes forward.
20. The menu bar menu opens with the app's name and its state, then Finish Setup… when a permission is missing, Pause Dockline, Settings… (Command-comma), About Dockline and Quit Dockline (Command-Q).
21. Each permission is one row, the same in the welcome window and in Settings, named as this macOS names it, with one button and a live state:
    - Allow… clears Dockline's own old entry, asks macOS, and opens the right list in System Settings when macOS shows no prompt.
    - While it waits, the row lists what to press there, and the window stays in view beside System Settings.
    - Allowed appears by itself, and Dockline's window comes back to the front. A refusal, or closing System Settings, brings Allow… back.
    - On macOS 27.3 and later only access to every app counts. Access to chosen apps shows as not enough, with the way to widen it.
    - A permission that needs a restart offers Restart Dockline, and the window you were in comes back after it.
22. The welcome window shows a live drawing, both permissions and the Launch at login switch. Its button, Esc and the close button end it the same way, and it never returns on its own. A later launch with a permission missing opens Settings > Permissions.
23. Launch at login starts on. It is registered when the welcome window closes, never before. The welcome window and Settings show the real state, and say so when it was switched off in System Settings.
24. Opening the app again, from Finder, Spotlight or its Dock icon, brings back the window that is open. With none open it shows the welcome window until that is finished, and Settings after that. A second launch hands over to the running copy; a newer version takes its place. SIGTERM is a normal quit.
25. Opened from a disk image, Downloads or the Desktop, Dockline offers to move itself to Applications first, once per place. It replaces only an older copy of itself, which goes to the Trash.
26. Releases are signed with the project's own certificate, the same one every time, so an update keeps its permissions. install.sh and scripts/package.sh check for it.
