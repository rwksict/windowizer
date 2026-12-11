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

- **New windows:** select faces, open Windowizer, set the values and click Apply. The new windows are selected and the dialog switches to the Edit tab, so you can adjust them right away.
- **Pane layout:** Vertical panes (rows, bottom up) and Horizontal panes (columns, left to right) take a count (`3`), proportions (`1,2,1`), a maximum (`<60"`: equal panes, as few as possible, none over 60"), or sizes (`24",60",*`: from the outer edge of the opening to the mullion centerlines, with `*` taking what's left; `24",1,2` splits what's left 1:2). A maximum can go in a list of sizes too: `24",<60",24"` makes 24" end panes and splits what's left into as few equal panes as possible, none over 60" (one `<` per field, not with `*` or proportions). On a curved wall (faces joined by soft edges), Horizontal panes divides the whole run along its profile into new flat segments, one column of panes each, keeping the run's ends where they are: `8` makes 8 segments, `<60"` as few as possible. Flat faces and corner windows are worked out face by face. Under a sloping head (or over a sloping sill), rows follow it: sizes from the sill stay parallel to the sill, sizes from the head parallel to the head, and `*` or proportions slope evenly between, lining up at every seam of a curved run. `=*` is a `*` sized where the opening is shortest and then kept at that size, so `24",=*,*,24"` gives a level mullion with the extra height going to the `*` row (it needs a `*` or a `<size` to take what's left). A `[ ]` pattern repeats between the sizes outside it: `24",72",[36",72"],24"` gives 24" and 72" panes, then 36", 72", 36"... until the far 24", with the last pattern pane taking what's left (if that would be under 6" of glass, it joins the pane before). One `[ ]` per field. A `<size` in the pattern uses the fewest repeats that keep those panes under it, all equal: `24",<72",[24",<72"],24"`. With `*`, proportions or a `<size` outside the brackets, the pattern repeats as many whole times as fit and the rest goes to them: `[24",72"],*` (a pattern can't mix a `<size` inside with `*` outside). A count before the brackets writes them out that many times before anything is sized, so any rule works inside: `24",3[*,24"]` is `24",*,24",*,24",*,24"`, and `3[*]` is three equal `*` panes (`3*` asks for the brackets). Counted brackets can appear more than once, alongside one open `[ ]`. `<60"` rows stay level under a sloping head: the mullions are spaced equally where the opening is tallest, and one that would come within 6" of the head stops at the vertical mullion. Patterns stay level too, repeating up from the sill until the head; with a `*`, the whole repeats are counted where the opening is shortest and the `*` row slopes. **Run lines to the head** (a style setting, off by default) lets level mullions run on into a sloping head instead of stopping at the vertical mullion; the slivers they cut off get the **Spandrel material** instead of glass. Arched and gable tops keep level rows. A pane field that can't be read turns red, says why, and Apply waits until it's fixed. With faces selected, the New tab shows their sizes.
- **Butt glazing (SSG):** check **Butt glazed** for a 2-sided structural silicone glazed window (Glass inset is turned off; a glass inset of 0 without it still leaves the panes open). The glass sits at the front, and the head, sill, jambs and mullions all sit behind it: the window is **Glass thickness** plus **Frame thickness** deep, and a wall that is too thick to cut through is opened that deep. **Silicone joints** (shown only with Butt glazed, on by default) leaves a 1/4" (6 mm) silicone joint between panes, centered on each mullion, filled with a `SiliconeColor` material; turned off, the panes meet edge to edge. The glass runs out to the outer edge of the frame; on curved and corner windows it stops half a joint short of each seam. A **Mullion height** (or width) of 0 draws no mullion there, so with Butt glazed the lites meet at a silicone joint with nothing behind it: full butt glazing. *Preview (work in progress, use at your own risk):* with Butt glazed and a **Mullion height** of 0, the window has no head, sill or horizontal framing at all, only jambs and vertical mullions (a glass fin wall when the frame material is glass), and the glass runs to the top and bottom of the opening. Every pane is glass, whatever its shape or size: Run lines to the head makes no spandrel panels here. Frame width and Glass thickness must be more than 0.
- **Curved and corner windows:** faces joined by soft or smooth edges (a curved wall) make one window, with a frame on each flat face and half a mullion where faces meet. With **Join corners** on (the default), selected faces that meet at a corner do the same. Pane counts apply to each face.
- **Edit a window:** select one window and the dialog switches to the Edit tab with that window's settings. Apply rebuilds it. Select several windows to edit them together: fields that differ show *mixed*, and Apply changes only the fields you change. Frame inset, Front side only and Join corners are locked there, because they set the wall opening. Select faces, or click New, to get your own values back. Windows made before 4.4 have no stored settings and can't be edited.
- **Styles:** a style is a named set of values kept in the model. Pick one in the **Style** list (at the top of the dialog) to fill in its values, and the windows you build follow it. Change a value and the list goes back to **[custom]**; picking **[custom]** brings back your own values. When you edit styled windows, **Changes go to** picks where Apply's changes go: **Selected windows only** (they get their own copy of the style, like `Storefront A#01`) or the style itself, which rebuilds every window that uses it. If the selection is every window of the style, Apply just updates it. With no window selected, pick a style on the Edit tab to change it: **Save and Apply** rebuilds every window that uses it, and **Save as...** makes a new style. An unstyled window whose values match a style is offered that style. Right-click windows for **Make Unique** and **Select Same Style**. Styles from older versions are copied in when a model is opened, and the old entries are left for older versions.
- **Style library:** **Add to library** keeps a model style in your library, so every model can use it. The **Style** list shows **In this model** first, then **Library**; building a window with a library style copies it into the model under the same ID, so the model still has it when you share it. Models keep their own copy: changing a style in the library doesn't change models that already use it, and **Save and Apply** on a model's style changes only that model. To share a change, select the style and click **Update library** (it asks before replacing). Editing a library-only style turns the dialog purple and the button reads **Save to library**, because that save changes the file every model can use. **Delete style** removes the selected style; windows that used it keep their shape but no longer follow a style, and it's one undo step. The library is `library.json` in `%APPDATA%\Smustard\Windowizer` (Windows) or `~/Library/Application Support/Smustard/Windowizer` (Mac).
- **Settings tab:** change the library folder (a shared folder works for an office), go back to the default, or open the folder. When a model and the library each have a different style with the same name (like "Main Entrance" on two projects), both are listed by default; you can show only the model's or only the library's. **Export model styles...** writes the model's styles to a file, and **Import into library...** merges a file into your library (a style with the same ID is replaced).
- **Paint tool:** Alt-click (Command-click on Mac) a window to pick up its settings and style, then click faces to build windows or click windows to change them. The right-click menu has **Pick Up Windowizer Settings** and **Apply Windowizer Settings** for selections.
- **Delete and restore:** right-click a window and choose **Delete Window (Restore Face)** to take it out and put the wall face back, as one undo step. Windowizer keeps a record of each window in the model, so a window erased by hand with the Eraser can come back too: **Extensions > Windowizer > Find Missing Windows** (or the list at the bottom of the dialog) shows them. **Restore** puts the face back and selects it, with the window's settings ready on the New tab; **Forget** drops it from the list. If the wall was changed since, the face is restored anyway and selected so you can check it; if the wall is gone, the window stays on the list. Copies of a window pasted into the model get their own records.
- **Group Window Parts:** right-click a window built with Make group off to gather its parts into a group.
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
