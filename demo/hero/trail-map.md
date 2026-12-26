# Trail Map

Offline hiking maps for your phone. Pick a **region**, download it once, and
walk without a signal. Start with the [user guide](https://example.com/guide).

## Release 2.0

- [x] Vector tiles, *half* the download size
- [x] Elevation profile for every route
- [ ] Share a route as a `.gpx` file
  - [x] Export
  - [ ] Import

> [!WARNING]
> Maps saved by version 1 must be downloaded **again** after the update.

### Regions

| Region | Size | Trails | Status |
| :-- | --: | --: | :-: |
| Alps | 420 MB | 1,240 | ready |
| Dolomites | 185 MB | 610 | ready |
| Pyrenees | 230 MB | 875 | *testing* |

### Load a region

```lua
local map = require("trailmap")

-- Download once, then read from disk.
map.open("alps", function(region)
  for _, trail in ipairs(region.trails) do
    print(trail.name, trail.length .. " km")
  end
end)
```

### How a download works

```mermaid
flowchart LR
  A[Pick region] --> B{On disk?}
  B -->|yes| C[Open map]
  B -->|no| D[Download]
  D --> E[(Storage)]
```

Every download is checked before the map opens.
