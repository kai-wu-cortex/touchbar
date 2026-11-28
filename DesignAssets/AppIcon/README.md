# Installed macOS app icon

`Selected-reference.png` is the user's selected right-notch concept. `TouchBarLab.png` is its transparent-background packaging derivative, centered on a 1024 × 1024 canvas. The built-in image tool removed the presentation backdrop; sips cropped the transparent canvas to standard icon margins. The layered Icon Composer reconstructions in the sibling directory remain alternative artwork, not the installed source.

`script/build_app_icon.sh` creates the ten standard 1x/2x PNG representations (16 through 1024 pixels) and packages them with Apple's `iconutil`. The main build script places `TouchBarLab.icns` in Contents/Resources and references it through CFBundleIconFile before signing. No Finder custom-icon override is required, so rebuilding retains the icon.

`LabBrand.icon` loads this same bundled ICNS once for the settings sidebar, the running application icon, and window miniaturization images. The app opts into AppKit's custom miniwindow images before NSApplication initializes, avoiding narrow Touch Bar content thumbnails in Dock window tiles. Section/navigation symbols remain semantic SF Symbols.

Background-removal prompt: Remove only the dark photographic backdrop outside the graphite rounded square, preserve the entire rim, wallpaper, right-notch controls and three-tile Dock, and export transparent alpha without redesigning the artwork.
