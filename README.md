# SaveTinker editors

Editors for [SaveTinker](https://github.com/mrissaoussama/SaveTinker).

| Editor | Console |
|---|---|
| Mario Kart 7 | 3DS |
| Kid Icarus: Uprising | 3DS |
| Super Kirby Clash | Switch |
| Hyrule Warriors: Age of Calamity | Switch |
| Final Fantasy Tactics: The Ivalice Chronicles | Switch, PC (Steam) |
| JSON Save Editor | Any game with JSON saves |
| Unreal Save Editor | Unreal Engine 4 and 5 games, plain or compressed |
| RPG Maker MV/MZ Save Editor | RPG Maker MV and MZ games (`.rpgsave`, `.rmmzsave`) |
| Easy Save 3 Editor | Unity games using Easy Save 3 (`.es3`, encrypted or not) |
| INI Save Editor | INI saves, GameMaker ds_map values, Godot ConfigFile |
| MessagePack Save Editor | MessagePack saves |
| Protobuf Save Editor | Protocol Buffers saves, without a schema |
| .NET BinaryFormatter Save Editor | Older Unity and XNA games |
| Python Pickle Save Editor | Python games |
| Ren'Py Save Editor | Ren'Py `.save` files and persistent data |
| Godot Save Editor | Godot 3 and 4 `store_var` saves |

Libraries other editors can depend on:

| Library | |
|---|---|
| `community.json-tree` | JSON scanner that keeps each value's position, and pages for a whole JSON tree |
| `community.save-formats` | INI, ds_map, MessagePack, protobuf, BinaryFormatter, pickle and Godot codecs, and a tree view |

The Nintendo game editors are ports of Marc Robledo's [savegame-editors](https://github.com/marcrobledo/savegame-editors)
(MIT, see `LICENSE-savegame-editors`).

The Final Fantasy Tactics: The Ivalice Chronicles editor is a port of sam-derby's
[Ivalice Companion](https://github.com/sam-derby/Ivalice-Companion), itself adapted from Nelveska's
[TICSaveEditor](https://github.com/Nelveska/TICSaveEditor) (both GPL-3.0), with the UMIF format and compression
dictionary from Nenkai's [FF16Tools](https://github.com/Nenkai/FF16Tools) (MIT). See its `NOTICE.md`.

Repository URL:

```
https://raw.githubusercontent.com/mrissaoussama/savetinker-editors/main/repo/repo.json
```

Update with `savetinker-cli pack editors repo`.
