# COD QoL for Linux

Quality-of-life tweaks for Call of Duty on Linux: FOV, FPS, a console and a few visual overrides. It uses [pika](https://github.com/delfianto/pika) to patch the running game.

## Supported games

| Game | Executables | Status |
|------|-------------|--------|
| Call of Duty 4 | `iw3sp.exe`, `iw3mp.exe` | Experimental |
| World at War | `CoDWaW.exe`, `CoDWaWmp.exe` | Experimental |
| Modern Warfare 2 (2009) | `iw4sp.exe`, `iw4mp.exe` | Verified |
| Black Ops | `BlackOps.exe`, `BlackOpsMP.exe` | Verified |
| Modern Warfare 3 (2011) | `iw5sp.exe`, `iw5mp.exe` | Verified |
| Black Ops II | `t6sp.exe`, `t6mp.exe`, `t6zm.exe` | Experimental |
| Ghosts | `iw6sp64_ship.exe`, `iw6mp64_ship.exe` | Verified |
| Advanced Warfare | `s1_sp64_ship.exe`, `s1_mp64_ship.exe` | Verified** |
| Black Ops III | `BlackOps3.exe` | Verified* |

*Black Ops III is verified only in Zombies.

**Advanced Warfare is verified in Campaign and Multiplayer, not in Exo Zombies.

## Requirements

- A supported game running under Wine or Proton
- [pika](https://github.com/delfianto/pika) or [this fork](https://github.com/reqlay/pika) on `PATH` (see Black Ops III and pika)
- `jq` and `bash`
- `flock`, for `--console` and the per-game instance lock
- GNU binutils, for Black Ops III FOV scaling

## Usage

```bash
./cod-qol.sh --fov 110 --fps 333
/path/to/script/cod-qol.sh --fov 90 --fov-scale 1.2 --fps 125 %command%
```

Keep `debug.sh` (for `--debug`) and `bo3-fov.s` (for Black Ops III FOV scaling)
next to the script.

### Flags

| Flag | Values | Controls |
|------|--------|----------|
| `--fov` | decimal, 1 to 180 (Black Ops III: 60 to 120) | Base `cg_fov` (hip-fire FOV; Black Ops III*) |
| `--fov-auto` | decimal, 60 to 120 | Target horizontal FOV at 16:9 (Black Ops III*) |
| `--fov-scale` | decimal, 0.2 to 2 | `cg_fovScale` (Black Ops III*: projection multiplier, reapplied by restarting the script after you move the FOV slider) |
| `--fps` | integer, 0 to 1000 | `com_maxfps` |
| `--lodbias` | decimal, -1000 to 0 | `r_lodBiasRigid` and `r_lodBiasSkinned` (Black Ops III: rigid only; not supported on Ghosts) |
| `--lodbias-model` | decimal, 0 to 10 | `r_modelLodBias` (Black Ops III) |
| `--dof` | `0` or `1` | `r_dof_enable` (Black Ops III `--dof 0`*) |
| `--fog` | `0` or `1` | `r_fog` |
| `--console` | none | Stock console (see below; Black Ops and Black Ops III*) |
| `--trust-addresses` | none | Use the saved addresses without checking them |
| `--address-file` | path | Address cache location (default `~/.cache/cod-qol/addresses.conf`) |

*These patch game code at fixed addresses of the supported Steam build:
`--console` on Black Ops and Black Ops III, the FOV flags and `--dof 0` on
Black Ops III. After a game update they stop with an error and change nothing.

Supported builds, by SteamDB patch notes:

- [Black Ops 87954](https://steamdb.info/patchnotes/87954/)
- [Black Ops Multiplayer 88267](https://steamdb.info/patchnotes/88267/)
- [Black Ops III 24784313](https://steamdb.info/patchnotes/24784313/)

### Settings file

`~/.config/cod-qol/settings.conf`, with one section per game executable. Keys
are the flag names without `--`. Command-line flags override the file.

```ini
[BlackOps3.exe]
fov-auto = 103

[iw5mp.exe]
fov = 100
fps = 300
```

`--console`, `--trust-addresses`, `--address-file` and `--debug` can't be set in
the file, and a section can't set both `fov-auto` and `fov-scale`.

## Console

`--console` unlocks the stock console.

- **Black Ops** (Campaign, solo Zombies): enables the console. Commands can be
  typed without a slash.
- **Black Ops Multiplayer**: enables slashless input.
- **Black Ops III**: experimental. Start it after the main menu has loaded and
  close the console before stopping the script.
- **Black Ops II**, **Modern Warfare 2** and **Advanced Warfare**: not supported.

## FOV scaling

`--fov-auto 112` renders a 112° horizontal FOV at 16:9 by setting
`cg_fovScale` from the target and the base `cg_fov`.

With `--fov`, the base FOV is locked. Without it, the script follows the live
`cg_fov` and keeps the rendered FOV at the target as you change it in game.

## Other settings

Black Ops III locks the dvars behind `--dof`, `--fog`, `--lodbias` and
`--lodbias-model`, so the script clears their lock flags first and restores
them on exit. `--dof 0` also patches the Black Ops III ADS depth of field.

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

When the script exits it unfreezes each value and writes back the value it had
before.

Only one instance can attach to a given game at a time.
