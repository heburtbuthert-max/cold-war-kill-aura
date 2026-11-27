# Cold War — Kill Aura

Auto-aim, auto-fire, auto-claim rifle exploit for *Cold War*. Solves the
game's ballistics (drag + gravity + substep raycast) exactly the way the
server does, so every shot lands where the server will resolve it —
including through walls, when it has the penetration budget.

## Install

Paste `killaura.luau` into any executor. It auto-starts on spawn.

```lua
exec(game:HttpGet("https://raw.githubusercontent.com/heburtbuthert-max/cold-war-kill-aura/main/killaura.luau"))
```

## API (`_G.KA`)

| Call | Purpose |
| --- | --- |
| `KA.start(range?)` | Start the loop. `range` in studs (default: weapon max reach). |
| `KA.stop()` | Stop. Returns shot/claim totals. |
| `KA.state()` | Live status: clip, range, shots, claims, last target, last error. |
| `KA.diag()` | Deeper dump: team, backpack, weapon config, player list. |
| `KA.test(name, n)` | Fire + claim `n` shots at player `name` with simple ballistic aim. |
| `KA.robust(name, n)` | Same, but with the full pierce-replay planner. |

## How it works

1. Reads the held weapon's muzzle velocity, drag, firerate and penetration
   from the game's own `WeaponConfigManager`.
2. Solves `dist(t) = (v0/k)(1 - e^(-kt))`, `drop = 0.5·g·t²` iteratively to
   get the correct lead direction and time-of-flight.
3. Replays the flight as substep rays (the server's own sweep) through the
   game's `Interactions.resolve`, counting pierce, penetration budget and
   ricochets — exactly as the server would.
4. Fires via the real `ShotCodec`/`Net` remotes with a fresh per-shot seed,
   then sends the hit claim at time-of-flight + 30 ms, gated on the victim
   still being alive and conscious.

Reloads, clip counts and reserve ammo are read from the weapon's real
`Magazine`/`Bullets` folders; the reload is sent through the game's own
`Weapon` remote.

## Notes

- Team-based: only targets players on a different team.
- Targets head first, torso on fallback, with small lateral nudge attempts
  to find a clean line through cover.
- All remote traffic uses the game's native payloads — nothing extra to
  fingerprint beyond normal shot volume.

## Credits

Built with **Qwen 27B uncensored** — no Claude involved.
