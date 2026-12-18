# SaveTinker editors

Editors for [SaveTinker](https://github.com/mrissaoussama/SaveTinker). Add this repository in the app:

```
https://raw.githubusercontent.com/mrissaoussama/savetinker-editors/main/repo/repo.json
```

| Editor | Runs on |
|---|---|
| Mario Kart 7 | 3DS |
| Kid Icarus: Uprising | 3DS |
| Team Kirby Clash Deluxe | 3DS |
| Kirby's Blowout Blast | 3DS |
| Super Smash Bros. Ultimate | Switch, Switch 2 |
| Zelda: Breath of the Wild | Switch, Switch 2 |
| Super Kirby Clash | Switch, Switch 2 |
| Hyrule Warriors: Age of Calamity | Switch, Switch 2 |
| The Legend of Zelda: Ocarina of Time | Switch 2 |
| Street Fighter 6 | Switch 2 |
| Final Fantasy VII Rebirth | Switch 2 (demo) |
| Final Fantasy Tactics: The Ivalice Chronicles | Switch, Switch 2, PC (Steam) |
| JSON | JSON saves |
| Unreal | Unreal Engine 4 and 5 saves |
| RPG Maker MV/MZ | `.rpgsave`, `.rmmzsave` |
| Easy Save 3 | Unity `.es3` saves |
| INI | INI, GameMaker ds_map, Godot ConfigFile |
| MessagePack | MessagePack saves |
| Protobuf | Protocol Buffers saves, no schema needed |
| .NET BinaryFormatter | Older Unity and XNA games |
| Python Pickle | Python games |
| Ren'Py | Ren'Py saves and persistent data |
| Godot | Godot 3 and 4 `store_var` saves |

Libraries: `community.json-tree` (position-preserving JSON) and `community.save-formats` (the codecs above plus a
tree view).

## Credits

- Nintendo game editors: ports of Marc Robledo's [savegame-editors](https://github.com/marcrobledo/savegame-editors)
  (MIT, `LICENSE-savegame-editors`).
- Final Fantasy Tactics: port of sam-derby's [Ivalice Companion](https://github.com/sam-derby/Ivalice-Companion)
  (GPL-3.0). See its `NOTICE.md`.
- Street Fighter 6: field names from alphazolam's [RE_RSZ](https://github.com/alphazolam/RE_RSZ).

## License

| Editors | License |
|---|---|
| Final Fantasy Tactics: The Ivalice Chronicles | GPL-3.0 (`LICENSE-GPL-3.0`) |
| Ports of Marc Robledo's editors | MIT, his copyright (`LICENSE-savegame-editors`) and mine for the port (`LICENSE`) |
| Everything else | MIT (`LICENSE`) |

Game names and data belong to their owners.

## Packing

```sh
savetinker-cli validate editors/*
savetinker-cli pack editors repo
```

Bump `version` in an editor's `manifest.json` before packing a change. `pack` keeps old zips. Delete the files in
`repo/editors/` that `repo/repo.json` no longer lists.
