# COD QoL for Linux

Quality-of-life tweaks for Call of Duty on Linux: FOV, FPS, a console and a few visual overrides. It uses [pika](https://github.com/delfianto/pika) to patch the running game.

## Supported games

The script works with these retail Windows executables under Wine or Proton.
Titles marked Experimental haven't been tested in game.

| Game | Executables | Status |
|------|-------------|--------|
| Call of Duty 4 | `iw3sp.exe`, `iw3mp.exe` | Experimental |
| World at War | `CoDWaW.exe`, `CoDWaWmp.exe` | Experimental |
| Modern Warfare 2 (2009) | `iw4sp.exe`, `iw4mp.exe` | Verified |
| Black Ops | `BlackOps.exe`, `BlackOpsMP.exe` | Verified |
| Modern Warfare 3 (2011) | `iw5sp.exe`, `iw5mp.exe` | Verified |
| Black Ops II | `t6sp.exe`, `t6mp.exe`, `t6zm.exe` | Experimental |
| Ghosts | `iw6sp64_ship.exe`, `iw6mp64_ship.exe` | Experimental |
| Advanced Warfare | `s1_sp64_ship.exe`, `s1_mp64_ship.exe` | Experimental |
| Black Ops III | `BlackOps3.exe` | Verified* |

*Black Ops III is verified only in Zombies.

## Requirements

- A supported game running under Wine or Proton
- [pika](https://github.com/delfianto/pika) or [this fork](https://github.com/reqlay/pika) on `PATH` (see Black Ops III and pika)
- `jq` and `bash`
- `flock`, for `--console` and the per-game instance lock
- GNU binutils, for Black Ops III FOV scaling

## Usage

Standalone, after the game is running:

```bash
./cod-qol.sh --fov 110 --fps 333
```

As a Steam launch option wrapper:

```
/path/to/script/cod-qol.sh --fov 90 --fov-scale 1.2 --fps 125 %command%
```

A `--` before the game command ends the script's options.

Keep `debug.sh` (for `--debug`) and `bo3-fov.s` (for Black Ops III FOV scaling)
next to the script.

### Flags

| Flag | Values | Controls |
|------|--------|----------|
| `--fov` | decimal, 1 to 180 (Black Ops III: 60 to 120) | Base `cg_fov` (hip-fire FOV; Black Ops III*) |
| `--fov-auto` | decimal, 60 to 120 | Target horizontal FOV at 16:9 (Black Ops III*) |
| `--fov-scale` | decimal, 0.2 to 2 | `cg_fovScale` (Black Ops III*: projection multiplier) |
| `--fps` | integer, 0 to 1000 | `com_maxfps` |
| `--lodbias` | decimal, -1000 to 0 | `r_lodBiasRigid` and `r_lodBiasSkinned` (Black Ops III: rigid only) |
| `--lodbias-model` | decimal, 0 to 10 | `r_modelLodBias` (Black Ops III) |
| `--dof` | `0` or `1` | `r_dof_enable` (Black Ops III `--dof 0`*) |
| `--fog` | `0` or `1` | `r_fog` |
| `--blur` | decimal, 0 or higher | `r_blur` |
| `--console` | none | Stock console (see below; Black Ops and Black Ops III*) |
| `--trust-addresses` | none | Use the saved addresses without checking them |
| `--address-file` | path | Address cache location (default `~/.cache/cod-qol/addresses.conf`) |

*These patch game code at fixed addresses of the supported Steam build:
`--console` on Black Ops and Black Ops III, the FOV flags and `--dof 0` on
Black Ops III. After a game update they stop with an error and change nothing.
Every other flag finds its addresses at runtime.

Supported builds, by SteamDB patch notes:

- [Black Ops 87954](https://steamdb.info/patchnotes/87954/)
- [Black Ops Multiplayer 88267](https://steamdb.info/patchnotes/88267/)
- [Black Ops III 24784313](https://steamdb.info/patchnotes/24784313/)

The script only applies the settings you give it and has no default values.

A flag the running title doesn't support, or a patch that fails, is logged and
skipped. The other flags still apply.

### Settings file

You can also keep settings in `~/.config/cod-qol/settings.conf`. The script
creates it on the first run with every setting commented out and explained.
Lines starting with `#` are comments, and so is anything after a `#` following
a value. Each game gets its own section, named after its executable, and only
the running game's section is read. Command-line flags override the file.

```ini
[BlackOps3.exe]
fov-auto = 103

[iw5mp.exe]
fov = 100
fps = 300
```

The keys are `fov`, `fov-scale`, `fov-auto`, `fps`, `lodbias`, `lodbias-model`,
`dof`, `fog` and `blur`, with the same values as the flags. `--console`,
`--trust-addresses` and `--debug` can't be set in the file, and a section can't
set both `fov-auto` and `fov-scale`.

## Console

`--console` unlocks the stock console. Press backtick or tilde to open it.

- **Black Ops** (Campaign, solo Zombies): enables the console. Commands can be
  typed without a slash. Use `cmd say` before chat text.
- **Black Ops Multiplayer**: enables slashless input. Enable the console in
  Game Options first.
- **Black Ops III**: experimental. Start it after the main menu has loaded and
  close the console before stopping the script.
- **Black Ops II**: not supported.

The script checks the executable against the supported Steam build before
patching, and restores the original code on exit.

## FOV scaling

`--fov-auto 112` renders a 112° horizontal FOV at 16:9. It approximates the
Affected ADS setting of newer titles by setting `cg_fovScale` from the target
and the base `cg_fov`.

With `--fov`, the base FOV is locked. Without it, the script follows the live
`cg_fov` and keeps the rendered FOV at the target as you change it in game.
High-zoom scopes may be affected.

On Black Ops III, `--fov-auto` follows the in-game FOV slider and `--fov` sets
and freezes it. Both scale hip fire and ADS equally. A numeric `--fov-scale`
needs a script restart after you move the slider. The frame rate cap is
`MaxFPS` in `players/config.ini`.

## Other settings

`--dof`, `--fog`, `--blur`, `--lodbias` and `--lodbias-model` find their dvars
by name and freeze the value. Black Ops III locks these dvars, so the script
clears the lock flags first and restores them on exit. `--dof 0` also patches
the Black Ops III ADS depth of field.

In Advanced Warfare the script sets `data_validation_allow_drop` to 0 before
changing `com_maxfps`, and skips the FPS override if that fails.

Some of these dvars are cheat-protected in older titles. Whether the value
holds in game is untested.

## Black Ops III code patches

The console, ADS depth of field and FOV scaling patch game code. Arxan's
integrity checks would crash the game after that, so the script disables them
first and restores them on exit. If [T7 Patch](https://github.com/Scroptss/T7Patch)
has already installed the bypass, the script reuses it and leaves it in place on
exit.

### Black Ops III and pika

Applying the bypass needs the `patch-batch` and `restore-batch` commands with
`--suspend`, which [this fork](https://github.com/reqlay/pika) provides.
Everything else works with upstream pika.

With upstream pika the script can still run if T7 Patch has already installed
the bypass, since there is nothing left to patch. This is untested. If the
script finds unpatched sites and your pika lacks those commands, it stops with
an error.

## How it works

1. In wrapper mode, the script waits for the game to appear in `pika ps`.
2. It starts `pika serve` if no daemon is reachable.
3. It finds the dvar addresses, using the saved ones if the values still look
   plausible and scanning memory otherwise.
4. It freezes the values with `pika freeze`, or under `--fov-auto` recomputes
   `cg_fovScale` from the live `cg_fov`.

Discovery scans for the dvar's name string, then for the `dvar_t` pointer to it,
then uses the default value of `cg_fov` to calibrate the offset of the live
value. It retries every 3 seconds for up to 2 minutes.

Found addresses are saved to the address file, and `--trust-addresses` skips the
plausibility check on them.

Only one instance can attach to a given game at a time.

## Testing status

Verified in game: FOV, FPS and scale on MW2, Black Ops and MW3. `--console` on
Black Ops Multiplayer and (menu only) Black Ops III. Black Ops III visual
overrides in the menu, and `--dof` in a match.

Not yet tested: everything else, including `--fov-auto` on every title and
Black Ops III stability in a match.
