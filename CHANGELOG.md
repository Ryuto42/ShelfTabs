# Changelog

## 0.2.0

- Fix windows of Chromium and Electron apps (Chrome, VS Code, Slack, etc.) not moving or resizing correctly when snapped or switched while an assistive app is running
- Fix the top snap being hard to trigger on screens with a notch; it now reaches just below the menu bar
- Drag the edge between two snapped windows to resize both at once, like Windows
- Snapped windows are remembered across restarts
- Fix dragging the edge of a snapped window restoring its size from before the snap
- Less work while idle: background checks run less often and pause while the screen is asleep or locked
- The app's core is now a library (ShelfTabsKit) so it can be embedded in Shoji

## 0.1.0

First public release.

- Group windows of any app into shelves and switch between them with tabs
- Integration with Finder and Preview native tabs, including switching tabs by hovering
- Window snapping by dragging and keyboard shortcuts
- Space reserved for third-party Dock apps
- Automatic switching between Liquid Glass and a solid style
- Recovery of hidden windows after a crash
- Automatic updates with Sparkle
- English and Japanese
