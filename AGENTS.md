# Switchblade extensions

The Blood plugin lives in `gif-search/native/`. Run `./gif-search/test-native.sh` against the sibling Switchblade fork to build and test it. The development launcher uses an isolated profile. Keep the provider logic in the plugin.

The released version of Search GIFs opens the AppKit picker in `gif-search/Picker.swift`. The installer in `gif-search/Install.command` generates the command manifest. The picker reads Switchblade’s appearance settings itself.

## Match the launcher

- Run `switchblade config list` to check `appearance`, `accent` and `glass.preset`. Resolve `system` using the current macOS appearance. Keep the user’s preferences unchanged.
- Use `accent` for command icons and plugin rows. Check the picker’s search caret, selection, panel fill, rim and text in both light and dark appearances.
Use the Switchblade SDK at revision `36280fba90a0e23009048263190ec0789e5eca35` as the design reference. Read its `AGENTS.md` and consult `src/ui/design.blood`, `src/ui/glass.blood` and `src/ui/theme_tables.blood` before changing the picker’s appearance. Keep edits in this project.

## Verify changes

Close any previous picker instance. Run `./install.sh`, confirm that `switchblade ext list` shows Search GIFs and launch it from Switchblade.

Compare the launcher and picker at the same display scale. Check the empty search field and a grid with a selected GIF. The picker’s `--check happy` command tests search and animation data only. It cannot verify the window’s appearance.
