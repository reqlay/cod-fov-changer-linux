# COD FOV Changer

Call of Duty FOV and FPS changer for Linux using [pika](https://github.com/delfianto/pika).

## Game executables

The script recognizes these retail Windows executables under Wine or Proton.
Experimental entries use the shared dvar discovery path and still need in-game testing.

| Game | Executables | Status |
|------|-------------|--------|
| Call of Duty 4: Modern Warfare | `iw3sp.exe`, `iw3mp.exe` | Experimental |
| World at War | `CoDWaW.exe`, `CoDWaWmp.exe` | Experimental |
| Modern Warfare 2 (2009) | `iw4sp.exe`, `iw4mp.exe` | Existing |
| Black Ops | `BlackOps.exe`, `BlackOpsMP.exe` | Existing |
| Modern Warfare 3 (2011) | `iw5sp.exe`, `iw5mp.exe` | Existing |
| Black Ops II | `t6sp.exe`, `t6mp.exe`, `t6zm.exe` | Experimental |
| Ghosts | `iw6sp64_ship.exe`, `iw6mp64_ship.exe` | Experimental |
| Advanced Warfare | `s1_sp64_ship.exe`, `s1_mp64_ship.exe` | Experimental |
| Black Ops III | `BlackOps3.exe` | Experimental FOV scaling in solo Zombies |

## Requirements

- Linux, with the game running under Wine/Proton
- [`pika`](https://github.com/delfianto/pika) installed and on `PATH`
- `jq` (used to parse `pika read --json` output)
- `bash`

## Usage

**Standalone** - run after the game's exe is already up:

```bash
./cod-fov-changer.sh --fov 110 --fps 333
```

**Wrapper** - use in launch options:

```
/path/to/script/cod-fov-changer.sh --fov 90 --fovscale 1.2 --fps 125 %command%
```

`--debug` requires `debug.sh` to be present alongside `cod-fov-changer.sh`
(i.e. a full checkout of this repo, not just the standalone script file).

### Flags

| Flag                 | Controls        | Default |
|----------------------|------------------|---------|
| `--fov`              | Base `cg_fov` (hip-fire FOV) | `90.0` |
| `--fov-auto <fov>`   | Target rendered horizontal FOV at 16:9 | off |
| `--fov-scale`, `--fovscale` | Numeric FOV scale | `1.0` |
| `--fps`              | `com_maxfps`     | `250`   |
| `--lodbias <bias>`    | `r_lodBiasRigid` and `r_lodBiasSkinned`, `-1000` to `0` (`r_lodBiasRigid` only in Black Ops III) | off |
| `--lodbias-model <bias>` | `r_modelLodBias` model detail, `0` to `10` (Black Ops III) | off |
| `--dof <0\|1>`        | `r_dof_enable` depth of field | off |
| `--fog <0\|1>`        | `r_fog` distance fog | off |
| `--blur <value>`     | `r_blur` screen blur | off |
| `--console`         | Native console in Black Ops Campaign and solo Zombies, slashless input in Black Ops Multiplayer, experimental native console in Black Ops III; out of scope for Black Ops II | off |
| `--force-config`     | use the saved config's addresses directly, with no validity check | off |
| `--config-file <path>` | read/write the config at this path instead of the default | off |

A flag the running title does not support, or a patch that cannot be applied,
is logged and skipped. The remaining flags still apply. Only a failure that
leaves nothing to do (the game's own image is not the supported build, or no
dvar addresses could be found and nothing else was applied) ends the run.

### Black Ops console

Start the stock Steam version of Black Ops in Campaign, solo Zombies, or Multiplayer and run
`./cod-fov-changer.sh --console`. Press the console key (backtick/tilde on
a US keyboard). Enter commands directly, for example `cg_fov`. Prefixes
`/` and `\` still work. Use `cmd say` before text you want to send as chat.
The usual FOV and FPS settings also apply.

The script requires `flock` for this flag and checks the running executable
against the supported Steam build before it patches memory. In Multiplayer,
enable the stock console in Game Options if needed. The script restores the original code when
it exits while the game is still running. The toggle behavior and key handler
locations were checked against [LinkerMod's console toggle](https://github.com/Nukem9/LinkerMod/blob/development/components/game_mod/cl_console.cpp)
and [key handler patches](https://github.com/Nukem9/LinkerMod/blob/development/components/game_mod/dllmain.cpp#L212-L216).

#### Slashless input

The stock console discards a line that does not start with `/` or `\`, so the
script inverts that branch. Both executables carry it, at one site each, and
both patches are `84 c0 75 35 90`: `test al,al` followed by `jne +0x35`, where
the game has `84 c0 74 37` (`je +0x37`). In the singleplayer executable the
branch follows a call, and the site at `0x5121ee` also drops that call
(`e8fd95efff84c07437`). In the multiplayer executable only the branch itself is
patched, at `0x422c9e`, because multiplayer already has the console.

Black Ops III does not need this: its two sites enable the console check and
its caller. Black Ops II has no console at all. To carry the behaviour to
another title, find that title's console line handler, then the branch that
rejects a line without a prefix — a call returning a bool in `al` and a
`test al,al`, or just the `test al,al` — and invert or NOP it from that
title's console function, adding the expected bytes to its signature list.

The sites are fixed offsets for one verified build, not pattern scans, and the
expected bytes are re-read before each write, so a game update disables the
patch instead of corrupting the game's input path.

### Black Ops II console

Black Ops II console support is out of scope for this project.

### Black Ops III console

In the stock Steam game, advance past the title screen and wait for the
main menu to finish loading. Then run `./cod-fov-changer.sh --console`
and press backtick/tilde on a US keyboard. The flag checks the running build
before patching. Add `--fov`, `--fov-auto`, or `--fov-scale` to apply FOV settings as well.
Close the console before stopping the script with Ctrl+C to restore the
original code. Like the FOV hook, it neutralizes the Arxan integrity checks
before patching and restores them on exit.

### Automatic FOV scaling

Use `./cod-fov-changer.sh --fov-auto 112` for a 112° horizontal hip-fire FOV
at 16:9 and an approximation of MW2019's low-zoom Affected ADS. `--fov-auto`
accepts 60° to 120° for Call of Duty 4 through Advanced Warfare. It converts
the target to a 4:3 horizontal reference angle and divides it by the base
`cg_fov` to set `cg_fovScale`.

Add `--fov 65` to lock the base FOV and freeze both dvars. Without `--fov`,
the script reads the live `cg_fov` and recomputes `cg_fovScale` whenever it
changes, so you can fine-tune the hip-fire FOV in game (or through the
console) while the rendered FOV stays at the target. The scale can change
high-zoom scopes. The formula still needs in-game verification per title
and mode.

With the base at 65°:

| Target FOV at 16:9 | `cg_fov` | `cg_fovScale` |
|-------------------:|---------:|--------------:|
| 103° | 65 | 1.332800 |
| 105° | 65 | 1.364484 |
| 112° | 65 | 1.477955 |
| 120° | 65 | 1.612643 |

### Black Ops III FOV

Run one of these commands while the stock Steam build is starting or running.

```bash
./cod-fov-changer.sh --fov-auto 103
./cod-fov-changer.sh --fov-scale 1.15
```

`--fov-auto` accepts a 16:9 horizontal target from 60° to 120° and keeps the
rendered FOV at that target while you move the in-game slider. It recomputes
the projection scale as tan(target/2)/tan(slider/2) whenever the slider
changes, so the target holds without restarting the script. Numeric mode
multiplies the camera's projection by the supplied value (0.2 to 2).
`--fov` sets the slider itself (60° to 120°) and freezes it; combine it with
`--fov-auto` to scale from a fixed base. Both modes apply the same projection
multiplier to hip fire and ADS. The camera's own FOV adjustments can make
the rendered angle differ slightly from the requested target.

BO3 FOV scaling requires GNU binutils, `flock`, and `bo3-fov.s`
alongside the script. The script waits for the FOV slider during startup. The BO3
implementation covers FOV only. In numeric mode, restart the script after
changing the slider; `--fov-auto` tracks the slider live. The hook uses fixed
addresses and checks the executable and
camera code before patching. A game update that changes those checks
requires a hook update. The script restores the original camera code on
exit. FOV scaling has been tested in solo Zombies.
The hook uses the same stage of the camera calculation as
[BOIII](https://github.com/Ezz-lol/boiii-free/blob/main/src/client/component/fov.cpp).

Both BO3 code patches first neutralize the game's Arxan runtime integrity
checks. Each check compares a checksum of a code region against its original
and folds the result into control flow, so an unhandled check crashes the game
some time after a patch lands rather than at the patch site. The script forces
every checksum comparison to report a match, using the same three in-place
patches as [BOIII's arxan component](https://github.com/Ezz-lol/boiii-free/blob/main/src/client/component/arxan.cpp),
applied in a single `pika patch-batch` call so the checks see a consistent
state. This needs a pika build with the `patch-batch` and `restore-batch`
commands. It restores the check code on exit with `pika restore-batch`.

[T7 Patch](https://github.com/Scroptss/T7Patch-src) replaces those same
comparisons from `DllMain`, so by the time this script attaches there are no
original idiom bytes left to find. The script therefore looks for the patched
form as well, using T7 Patch's own site counts (518 / 259 / 847), and reuses a
bypass that is already installed instead of reporting an error or patching over
it. It leaves that bypass in place on exit, because T7 Patch counts a complete
bypass from another module as its own and never re-applies it. T7 Patch
re-applies its patches once when the game signals readiness, which is roughly
when this script attaches, so a scan whose expected bytes change underneath it
is retried instead of ending the run. If the script
owns the bypass and T7 Patch is loaded when the script exits, the script leaves
the bypass installed for the same reason.

For the BO3 frame rate cap, set `MaxFPS` in `players/config.ini` before
starting the game. The stock config lists `0` for uncapped and supports
caps up to `1000`.

### Other game settings

`--dof 0` disables depth of field, `--fog 0` disables distance fog, and
`--blur` sets the blur amount (`0` disables it). `--lodbias` sets
`r_lodBiasRigid` and `r_lodBiasSkinned` (`-1000` to `0`); use `-1000` to
delay the switch to lower-detail models. `--lodbias-model` sets
`r_modelLodBias` (`0` to `10`), a model detail level where higher is better:
the default is `1` and `10` forces the highest available LODs. It is a
console dvar, not a `config.ini` setting (the stock config exposes
`MeshQuality` for model quality instead).

Black Ops III locks these dvars behind cheat and read-only flags. The script
clears the flags, freezes the value so the game cannot reset it, and restores
the original flags and values on exit. On the other titles it discovers each
dvar by name and freezes the value directly. Discovery retries three times
(3 seconds apart) for dvars the game has not registered yet, then skips any
that stay missing and applies the rest. Run standalone in a loaded level if
the game registers a dvar after the main menu.

Which dvars each title registers, from retail dvar dumps (still needs in-game
verification per title):

| Flag | CoD4 | WaW | MW2 | BO1 | MW3 | BO2 | Ghosts | AW | BO3 |
|------|------|-----|-----|-----|-----|-----|--------|----|----|
| `--dof` | – | yes | yes | yes | yes | yes | yes | yes | yes |
| `--fog` | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| `--blur` | – | yes | yes | yes | yes | yes | yes | yes | yes |
| `--lodbias` | yes | yes | yes | yes | yes | yes | yes | yes | rigid only |
| `--lodbias-model` | – | – | – | – | – | – | – | – | yes |

Several of these dvars are cheat-protected in the older titles (`r_fog` in
CoD4/WaW/MW2, `r_blur` in MW2/BO1). The freeze writes memory directly, which
bypasses the console's cheat check, but whether the value holds in game
needs verification.

`--dof 0` also patches the aim-down-sights DOF code path in Black Ops III.
Retail BO3 updates ADS DOF without reading `r_dof_enable`, so freezing the
dvar alone leaves the aim-down-sights blur in place. The patch forces that
site to skip the update, the same approach
[BOIII](https://github.com/Ezz-lol/boiii-free/blob/main/src/client/component/dvar_patches.cpp)
uses. Because it is a code patch, `--dof 0` neutralizes the Arxan integrity
checks and restores them on exit, like the console and FOV patches.

In Advanced Warfare, the script sets `data_validation_allow_drop` to `0`
before changing `com_maxfps`. If it cannot apply the workaround, it skips
the FPS override. When the script stops while the game is still running, it
restores the original FPS cap before restoring the validation setting.

## How it works

1. In wrapper mode, starts the script with the game then waits for it to show up in `pika ps`. 
   In standalone mode, the game needs to already be running.
2. Starts a `pika serve` daemon at its default socket
   (`/tmp/pika.sock`) if one isn't already reachable there.
3. Locates `cg_fov`/`cg_fovScale`/`com_maxfps`'s live addresses: uses the
   saved config if one exists and its values still look plausible,
   otherwise pattern-scans the game's memory (see "Dynamic address
   discovery" below) and saves the result for next time - unless
   `--force-config` was passed (see "Saved address config").
4. Freezes the values via `pika freeze`, which rewrites each one
   every 250ms in the daemon for as long as the game runs. With `--fov-auto`
   and no `--fov`, `cg_fov` stays live and the script recomputes `cg_fovScale`
   from it every 250ms instead.

A per-game lock allows only one attached instance: a second invocation for
the same executable exits with an error before patching or freezing. The
kernel releases the lock when the script exits, including on a crash.

When a visual override flag (`--dof`, `--fog`, `--blur`, `--lodbias`,
`--lodbias-model`) is supplied, the script scans for its dvars at runtime.
It applies the value to each dvar for which it finds a unique candidate
(the float dvars must hold 0 in the reset slot, the bool dvars a plausible
live value), retrying three times before skipping a dvar that stays missing.
This also runs when FOV and FPS addresses come from config. The config stores
only the FOV and FPS addresses.

## Dynamic address discovery

Scans start at the game exe's image base (its lowest region in `pika maps`).
Name strings and pointers must fall inside the image, whose size comes from
the PE header's `SizeOfImage` (Wine can map only the header page from the exe
file).

1. AOB-scans process memory for the dvar's ASCII name (e.g. `cg_fov`)
   to find where the name string itself lives.
2. AOB-scans for a 4-aligned pointer value equal to that address, to find
   the `dvar_t` struct field that references it. The pointer is 4 or 8
   bytes depending on whether the exe's PE header says it is 32-bit or 64-bit.
3. For `cg_fov` only: probes a small offset window from that field, from
   high to low, for its known default value (`65.0`) in the reset slot. This
   calibrates the byte offset from that field to the dvar's live value. The
   same struct-layout offset applies to every dvar, so it's derived once and reused.
4. Repeats steps 1-2 for `cg_fovScale`/`com_maxfps` and applies the same
   offset to each. A `cg_fovScale` candidate must hold `1.0` in its reset
   slot (0x20 past the live value). A `com_maxfps` candidate must have a
   plausible live value.

If discovery fails, it retries every 3 seconds for up to 2 minutes before giving up.

## Config

Once addresses are found they are saved to 
`${XDG_CONFIG_HOME:-$HOME/.config}/cod-fov-changer.conf` overridable with `--config-file <path>` 
and reused on subsequent runs instead of re-scanning.

- **Default**: if the config has a section for the current binary and all
  three addresses in it read back a plausible value for their dvar
  (`config_values_plausible`, e.g. `cg_fov` between 1 and 180), use them
  directly, skipping discovery. Otherwise (missing, incomplete, or a value
  out of range) fall back to full discovery as normal, and save the fresh
  result on success.
- **`--force-config`**: use the saved config directly with no validity
  check at all - errors out if there's no usable section for the current
  binary yet.

## Verification checklist

Status per title: ✓ live-verified, E experimental (needs in-game testing),
– unavailable.

| | CoD4 | WaW | MW2 | BO1 | MW3 | BO2 | Ghosts | AW | BO3 |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| FOV / FPS / scale | E | E | ✓ | ✓ | ✓ | E | E | E | E (solo Zombies only) |
| `--fov-auto` | E | E | E | E | E | E | E | E | E |
| `--lodbias` | E | E | E | ✓ hold only | E | E | E | E | ✓ menu |
| `--lodbias-model` | – | – | – | – | – | – | – | – | mech ✓, value E |
| `--dof` | – | E | E | E | E | E | E | E | ✓ in match |
| `--fog` | E | E | E | E | E | E | E | E | ✓ menu |
| `--blur` | – | E | E | E | E | E | E | E | ✓ menu |
| `--console` | – | – | – | ✓ MP | – | – | – | – | ✓ menu, E stability |

The BO3 `--lodbias-model` mechanism (unlock/freeze/restore) was menu-verified
with the old wrong range; it needs a retest at `10`.

### FOV model

- [ ] `--fov-auto` tracking on CoD4–AW: adjust hip FOV in game or through the console, confirm the rendered FOV holds at the target
- [ ] `--fov-auto` + `--fov` locked-base path on CoD4–AW
- [ ] BO3 `--fov` slider write and freeze
- [ ] BO3 `--fov-auto` under the new flag
- [ ] Auto-scale formula per title and mode, including high-zoom scopes

### Visual overrides

- [ ] CoD4–AW discovery and hold, especially cheat-protected `r_fog` (CoD4/WaW/MW2) and `r_blur` (MW2/BO1) in a match
- [ ] Ghosts/AW `r_lodBias*` discovery (PC configs list them, console dumps do not)
- [ ] CoD4 `--dof`/`--blur` graceful skip, and the retry-then-continue path generally
- [ ] BO1 LOD bias visual effect at `-1000` and across a map transition (value hold confirmed 2026-11-24)
- [ ] `--dof 0` removes ADS blur on WaW/MW3/BO2/Ghosts (BO1 and MW2 confirmed via documentation)
- [ ] AW: whether `r_dof_enable 0` removes ADS blur despite the physical DOF subsystem (`r_dof_physical_*`)

### r_modelLodBias

- [ ] Read the engine min/max from the live dvar struct (0–10 is the documented community range)
- [ ] Visual confirmation of `10` versus the default `1`, and hold across menu→match (it can cheat-lock in a match)

### Black Ops III

- [ ] Stability through menu→match and during gameplay (console + FOV hook + integrity checks)
- [ ] Live slider tracking within a single run (mock-verified only)
- [ ] FOV scaling beyond solo Zombies (Campaign, MP, co-op)
- [ ] Locked dvars and LOD bias hold in a match
- [ ] Main-menu DLC-check stutter fix (compare frametimes before and after)

### Baseline and infrastructure

- [ ] CoD4, WaW, BO2, Ghosts, AW: first in-game pass of basic FOV/FPS discovery and freezing
- [ ] Instance lock: a second invocation is refused while a game is attached

### Deferred

- BO4 support: investigated, not implemented; needs an installed game to develop the injected stub against
- BO1 Zombies security work: on hold. BO3 security port: discussed, unimplemented
