<img src="assets/icon.svg" width="64" height="64" alt="">

# Switchblade extensions

These are the extensions I use with [Switchblade](https://github.com/anomalyco/switchblade). Each extension has its own folder and release tags.

## Search GIFs

Open Switchblade, run **Search GIFs** and type a phrase such as “happy dance”. Use the arrow keys to select an animated preview.

| Control | Action |
| --- | --- |
| Return or click | Copy the GIF. |
| Command-Return | Copy its link. |
| Escape | Close the picker. |

If an app only pastes the first frame, try pasting the link.

The picker opens a native macOS window and reads Switchblade’s appearance, glass and accent settings. It sends searches to Tenor and downloads previews from media.tenor.com. It needs no API key, but changes to Tenor’s search pages could break it. [Raycast’s GIF Search](https://www.raycast.com/josephschmitt/gif-search) inspired this extension.

### Install

Use a Mac with Apple silicon and macOS 15 or later. Install Switchblade in `/Applications` and close any running GIF picker before updating.

- **From source**, install Xcode Command Line Tools, clone this repository and run `./install.sh` from the repository root.
- **From a [GitHub release](https://github.com/wicksipedia/switchblade-extensions/releases)**, download the ZIP and its checksum. Run `shasum -a 256 -c <checksum-file>` using the downloaded checksum filename. Unzip the archive and run `./Install.command` in the extracted folder. The app uses an ad hoc signature and is not notarised. If macOS blocks it, build from source.

The installer places the picker in `~/Applications/GIFSearch.app` and registers the command with Switchblade. To remove it, run `switchblade ext remove gif-search` and move the app to the Trash.

### Verify

Run `switchblade ext list` and look for `gif-search`. To check live search and animation, run the following command.

```sh
~/Applications/GIFSearch.app/Contents/MacOS/GIFSearch --check happy
```

## Publish a release

CI builds and checks the package on pull requests and pushes to main. Run `./package.sh 0.1.0` locally to test the same process. It writes a ZIP and SHA-256 checksum to `dist/`.

To publish, use a new version number and tag the tested commit on main. For example, these commands publish version 0.1.0.

```sh
git tag gif-search-v0.1.0
git push origin gif-search-v0.1.0
```

GitHub Actions builds the package on an Apple silicon runner, checks the extracted app and publishes both files to a GitHub release. Give future extensions their own tag prefix and release workflow.
