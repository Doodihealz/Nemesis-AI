# Nemesis AI

A skirmish opponent for Supreme Commander: Forged Alliance with FA Remastered. Nemesis uses standard income, build speed and vision. It manages expansion, raids, combined arms and siege warfare. It can play on its own or alongside the FA Remastered M28 variant.

## Install

1. [Download Nemesis-AI.zip](https://github.com/Doodihealz/Nemesis-AI/releases/latest/download/Nemesis-AI.zip) from the [latest release](https://github.com/Doodihealz/Nemesis-AI/releases/latest).
2. Extract it into the game's `mods` directory. Check that `mods/nemesis-ai/mod_info.lua` exists without a second nested folder.
3. Enable **Nemesis AI** in the mod manager, select **AI: Nemesis AI** for a skirmish slot and start a new match.

The release ZIP contains the ready-to-play mod. The source tree has build markers that the assembler expands for standalone and mixed games. Release tags track the AI revision. The lobby compatibility number stays stable across compatible updates.

## Delegate your units

In campaign, choose **Delegate entire army** once. Nemesis also picks up completed units, reinforcements, captures and units unlocked by the mission. **Take back selection** keeps those units manual until you delegate them again or start a fresh army handoff. **Return to manual** stops delegation and factory AUTO.

For skirmishes, set **Combined AI-Human armies** to **Yes (toggle for all units)**. With Nemesis enabled, the shared order slots send commands to Nemesis, including when the M28 variant is loaded. **Nemesis AI Control** delegates selected units. **AUTO** delegates future combat units from a factory and leaves its queue to you.

The player controller handles idle units and respects queued orders. It keeps your human army and mission ownership intact. It does not turn you into a skirmish opponent.

## Build and test

With Python 3.10 or newer, run these from the repository root to test the assembler and create a readable build in a fresh directory.

```sh
python3 -B test_build.py
python3 -B assemble.py preview
```

The playable folder is `preview/ai/nemesis-ai/`. To make an optimized release on Linux, set `O` to the FA Remastered installation containing `tools/lean_mod.py` and `VM` to the FA Lua interpreter executable.

```sh
python3 -B assemble.py build --release
python3 -B ui-test/verify.py build/mods/nemesis-ai
```

The release command checks both builds and writes `build/Nemesis-Runtime.zip`. The separate UI test requires the game assets, the FA Remastered UI executable and the bundled M28 variant. Each build requires a fresh output directory. The commands leave the installed mod untouched.

## Where to edit

Edit `source/nemesis-ai/` and `parts/`. The assembler verifies the shipped files against `runtime-files.txt`.

| Concern | Editable owner |
|---|---|
| Lobby and brain startup | `source/nemesis-ai/lua/AI/CustomAIs_v2/NemesisAI.lua` and `source/nemesis-ai/hook/lua/aibrains/index.lua` |
| Standalone parent and bindings | `source/nemesis-ai/lua/AI/M28*.lua`. The loader uses the active M28 variant as parent in mixed games. |
| Shared decisions | `source/nemesis-ai/hook/mods/m28-variant/lua/AI/` inside **Nemesis**. The build also includes these policies in standalone modules. Never apply these edits to the original M28 directory. |
| Tactical micro | `parts/M28Micro/` owns DodgeBomb, AllIn and Tactics. Each is inserted once into each layout at the original lexical position. |
| Land and missiles | `parts/M28Land/ZoneCombat.lua`, `Battery.lua`, `Recovery.lua` and `parts/M28Building/MissileLaunch.lua` hold the large adapted functions. Their hook files own the surrounding strategy and selection rules. |
| Engineering | `parts/M28Engineer/Construction.lua` owns placement, immediate wreck response and assistance. The engineer hook owns the later harvest, fortification and pass controllers. |
| Contact, strategy and damage | `source/nemesis-ai/lua/AI/NemesisIntel.lua`, `NemesisStrategy.lua`, `NemesisAir.lua` and `NemesisBlast.lua` |
| Player delegation | `NemesisControl.lua` owns unit handoffs and `NemesisPlayerOrders.lua` handles idle orders. The hooks in `source/nemesis-ai/hook/lua/` connect the UI, simulation callbacks and factories. |

## Credits and license

Nemesis builds on [maudlin27's M28AI](https://github.com/maudlin27/M28AI) v326 and its FA Remastered variant. Nemesis changes are distributed under [CC BY-NC-SA 4.0](source/nemesis-ai/LICENSE). Third-party code retains its original notices and terms.
