# Windowizer

A SketchUp extension that makes storefront windows from selected faces.

## Install

Copy these into your SketchUp `Plugins` folder:

```
smustard_Windowizer.rb
smustard_Windowizer/
```

Then restart SketchUp. Windowizer appears under **Extensions > Windowizer**, on the **Windowizer** toolbar, and in the right-click menu, and can be turned on or off in **Extension Manager**.

## Using it

- **New windows:** select faces, open Windowizer, set the values and click Apply.
- **Curved and corner windows:** faces joined by soft or smooth edges (a curved wall) make one window, with a frame on each flat face and half a mullion where faces meet. With **Join corners** on (the default), selected faces that meet at a corner do the same. Pane counts apply to each face.
- **Edit a window:** select one window and the dialog switches to the Edit tab with that window's settings. Apply rebuilds it. Frame inset, Front side only and Join corners are locked there, because they set the wall opening. Select faces, or click New, to get your own values back. Windows made before 4.4 have no stored settings and can't be edited.
- **Paint tool:** Alt-click (Command-click on Mac) a window to pick up its settings and style, then click faces to build windows or click windows to change them. The right-click menu has **Pick Up Windowizer Settings** and **Apply Windowizer Settings** for selections.
- **Windowizer 3 windows:** right-click and choose **Convert Windowizer 3 Window**. Their flat panes are removed and the face is left selected, with the v3 settings in the dialog, ready to Apply.

### Upgrading from 4.1.x

Delete `smustard_windowizer.rb` and the `smustard_windowizer` folder (lowercase w) before copying in the new ones. The loader was renamed to match the other Smustard extensions.

### Upgrading from Windowizer 4.0

Delete these old files from `Plugins` first:

```
windowizer4.rb
windowizer4stylemanager.rb
windowizer4-en-US.html
windowizer4languages/
offset.rb
arraysum.rb
array_to.rb
getMaterials.rb
```

(Keep `offset.rb`, `arraysum.rb`, `array_to.rb` or `getMaterials.rb` only if another plugin of yours still needs them.)

Styles saved in your models still load.

## Translations

Dialog text comes from `smustard_Windowizer/strings/<locale>.strings` (for example `de.strings` or `pt-BR.strings`), one line per label:

```
"Frame width" = "Rahmenbreite";
```

Anything without a translation shows in English. To add a language, copy an existing file and rename it to SketchUp's locale code.
