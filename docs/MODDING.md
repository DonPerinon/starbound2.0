# Modding Starbound 2.0 (extension mods)

A first guide for third-party modders who want to extend Starbound 2.0 (SB2) without forking it.

> **Status: v0.1 to v0.5, pre-release (updated 2026-12-31).** Everything here describes the code on
> `claude/release-main` today. The JSON schemas below work and are validated, but **none of them is frozen before
> v0.5** (see the roadmap: v0.5 = stable schemas, this document in final form, reference example mod; v1.0 = public
> Lua hooks). Expect field additions and possibly renames before v0.5. The merchant hook (M6) and the universe day
> host (on the engine fork, F2) are wired; most systems added in December 2026 (company, player power,
> terraforming, forecast, grid/fluid/field objects) have not been tested in game yet. Open limitations are in
> `KNOWN_ISSUES.md`.
>
> **Engine.** SB2's target engine is its own OpenStarbound fork (`docs/engine-fork.md`). Several features below
> only work on the fork and feature-detect the engine Lua API (section 10); on another engine they stay off and say
> why.

Stability legend used below:

| Mark | Meaning |
|---|---|
| **Provisional** | Validated JSON schema, intended to survive to v0.5, may still change (additions likely, renames possible). |
| **Internal** | Used by SB2 itself; do not patch or depend on it. May change any release. |
| **Not wired** | Schema exists and is validated in tests, but the engine glue that would use it in-game is not written yet. |

---

## 1. How the project is structured

| Path in repo | Installed as | What it is |
|---|---|---|
| `mod/` | `mods/sb2/` (mod name `starbound-2.0`) | The SB2 mod: Lua in `scripts/`, data in `configs/`, objects in `objects/`. Asset root is `mod/`, so `mod/configs/x.config` is the asset `/configs/x.config`. |
| `mod_fu_cs/` | `mods/sb2_fu_cs/` (mod name `starbound-2.0-fu-cs`) | Companion mod: Czech translation of FU, vanilla, Arcana, Elithian Races. Generated patches (not in git, built by `tools/local_dev.py install` from `translations/*.json`). Independent of SB2 gameplay; do not depend on it. |

**Frackin' Universe is a hard dependency**, enforced in two places:

1. `_metadata` uses `"includes": ["FrackinUniverse"]` (load order only). It deliberately does **not** use
   `requires`: with FU from the Steam Workshop, `requires` makes the game fail at start because Workshop content
   is loaded in a second pass.
2. At runtime every engine entry point calls `sb2_fu_check.assertPresent()` in `init()`. It reads
   `/configs/sb2_dependencies.config` and checks that at least one of `any_of_assets` exists per dependency.
   If not, it logs and raises `[SB2] FATAL: missing hard dependency: FrackinUniverse (<hint>)`.

Every SB2 config is loaded through `sb2_config.load(path)` (`root.assetJson`, so **patches from other mods are
already applied** when SB2 reads it). The loader fails with `[SB2] config not found or not a table: <path>` or
`[SB2] config <path> has no schema_version` if the result is broken. Results are cached per Lua context.

## 2. Setting up an extension mod

An extension mod is a normal Starbound mod folder that ships **JSON patches** against SB2 configs. SB2 only reads
fixed asset paths (`/configs/sb2_*.config`, `/configs/lang/<lang>.config`), so a new file of your own will not be
picked up: you must patch the existing ones. Never copy an SB2 config into your mod (a full copy overrides SB2's
file and silently drops future SB2 changes and other extensions' patches).

### 2.1 `_metadata`

```json
{
  "name": "sb2-yourmod",
  "friendlyName": "Starbound 2.0 - Your Extension",
  "description": "...",
  "author": "you",
  "version": "0.1.0",
  "includes": ["FrackinUniverse", "starbound-2.0"],
  "priority": 10000
}
```

- `includes` must list **both** `FrackinUniverse` and `starbound-2.0` (SB2's `name`), so your patches are applied
  after SB2's files exist. Use `includes`, not `requires`, for the same Workshop reason as above.
- `priority`: SB2 uses `9999`; use something higher (e.g. `10000`) as a tie-breaker. `includes` is what actually
  guarantees ordering.
- You do not need your own FU check: SB2's `assertPresent()` already crashes loudly without FU.

### 2.2 Patching SB2 configs (RFC 6902)

Starbound applies `<asset path>.patch` files: a JSON array of RFC 6902 operations (`add`, `replace`, `remove`,
`test`, `move`, `copy`). The file sits at the same relative path as the patched asset.

| To change asset | Put your patch at |
|---|---|
| `/configs/sb2_economy_tags.config` | `yourmod/configs/sb2_economy_tags.config.patch` |
| `/configs/lang/en.config` | `yourmod/configs/lang/en.config.patch` |

Rules of thumb:

- `add` for new keys (`/item_overrides/goldbar`, `/factions/penguin`, `/strings/faction.penguin`).
- `replace` only for keys that exist (tuning a number). A `replace` on a missing path fails the patch.
- Append to arrays with `/-` (`/tracked_fu_tags/-`). Never insert at index 0 of `tracked_fu_tags` (order matters, see 3.1).
- Use `test` before a `replace` if you depend on SB2's current value.
- Keys containing `/` need `~1` escaping in the path; SB2 keys use `.` and `_`, which need no escaping.
- Do not touch `schema_version` (see section 5).

After changing patches, restart the game. Check `starbound.log` for patch errors and `[SB2]` lines
(`python3 tools/local_dev.py log` filters them when working in the SB2 repo).

## 3. Config reference

All configs live under `/configs/`. Types: `int` = whole number, `num` = number, `str` = string.

### 3.1 Commodities and economy categories: `sb2_economy_tags.config` (Provisional)

Decides which items the Dynamic Pricing System (DPS) tracks, their category, and per-item parameters.
Validated by `sb2_economy_tags.validate()`.

| Field | Type | Required | Notes |
|---|---|---|---|
| `schema_version` | int | yes | Must be `1`, else `tags config schema_version must be 1`. |
| `tracked_fu_tags` | list of str | yes | Categories = item tags that make an item tracked. **Order matters**: the first tag in this list that the item carries is its category, and an `sb2_dynamic` item with no tracked tag falls back to `tracked_fu_tags[1]`. Append only. |
| `category_defaults` | map category -> params | yes | Every entry of `tracked_fu_tags` needs one, else `tracked tag '<x>' has no category_defaults entry`. |
| `category_defaults.<cat>.daily_turnover_baseline` | num | no | Units per station per economy day; denominator of player price impact. Fallback `sb2_economy.config` `default_daily_turnover_baseline`. |
| `category_defaults.<cat>.decay_factor` | num (0..1) | no | Daily mean reversion of modifiers toward neutral. Fallback `default_decay_factor`. |
| `category_defaults.<cat>.jitter_amplitude` | num | no | Max daily random price wobble (one item per station per day). Fallback `default_jitter_amplitude`. |
| `item_overrides` | map item id -> override | no (defaults to `{}`) | Per-item override. Keys are item ids (`goldbar`). |
| `item_overrides.<item>.category` | str | no | Forces the category regardless of tags. **Must be a key of `category_defaults`**: this is not checked at load, a typo crashes later with `unknown category '<x>' for item <item>`. |
| `item_overrides.<item>.daily_turnover_baseline` / `decay_factor` / `jitter_amplitude` | num | no | Override the category defaults for this item. |
| `opt_in_override_tag` | str | no (default `sb2_dynamic`) | Item tag that opts an untagged item in. |
| `opt_out_override_tag` | str | no (default `sb2_static`) | Item tag that opts an item out; beats everything else. |

Category resolution order (`resolveCategory`): opt-out tag -> `item_overrides.<item>.category` -> first matching
`tracked_fu_tags` entry -> opt-in tag (falls back to the first category) -> not tracked (static FU price).

**Add a commodity (existing category):** one `add` on `/item_overrides/<itemid>`.

**Add a category:** append to `tracked_fu_tags` and add `category_defaults/<cat>`; also add
`market.cat.<cat>` to every language pack (there is no filter button for it yet, see section 8; it shows under "all").

Notes:
- `item_overrides` also feeds the convoy scheduler: a station that exports a category but has no `export_items`
  ships the first `items_per_convoy` override items of that category, sorted by id.
- `scanTaxonomyDrift` checks (on a sorted sample of 20 overrides) whether an override item still carries its
  category as a tag; an override into a category the item has no tag for counts as drift. It is advisory and not
  wired to anything yet.
- **Wired since M6 (PR #8)**, see `docs/merchant-hook.md`; tracked items get economy prices at FU/vanilla
  merchants on registered stations (terminal or automatic station). The note below is historical. Before M6 only
  the terminal's admin "Seed demo" (which builds a demo market from `item_overrides`) and the convoy fallback above
  read this config in-game. Which item config field supplies the item's tag list is decided with M6.

### 3.2 Pricing parameters: `sb2_economy.config` (Provisional, no dedicated validator)

Price formula (`sb2_pricing.computePrice`):

```
final = base * M_local * (1 + A_regional) * M_global * (1 + P_pressure), clamped to [min_price_factor*base, max_price_factor*base], integer, >= 1
```

| Field | Type | Used by | Meaning |
|---|---|---|---|
| `schema_version` | int | loader | Must be a number (only check). Keep `1`. |
| `tick_realtime_seconds` | num | (unused) | Reserved for the day tick host (M5). |
| `recompute_max_age_days` | int | market state | Price is stale after this many days without recompute. |
| `inactivity_threshold_days` | int | market, trade flow, day step | Days simulated one by one after absence; beyond that one batch decay / skipped scheduling. |
| `impact_coefficient` | num | pricing | Player pressure: `delta = ±impact_coefficient * ln(1 + share * scale_factor)`, `share = volume / baseline`. |
| `scale_factor` | num | pricing | See above. |
| `player_pressure_cap` | num | pricing | `P_pressure` clamp `[-cap, +cap]`. |
| `extreme_share_threshold` | num | market state | Transaction with `share` above this emits a neighbour event. |
| `extreme_neighbor_modifier` | num | market state | Magnitude of that event. |
| `extreme_neighbor_days` | int | market state | Its duration. |
| `min_price_factor`, `max_price_factor` | num | pricing | Final clamp as multiple of base. |
| `default_decay_factor`, `default_jitter_amplitude`, `default_daily_turnover_baseline` | num | tags, market | Fallbacks when a category/item has none. |
| `top_reasons_count` | int | pricing | How many price reasons the UI shows. |
| `modifier_bounds.local_min/local_max` | num | pricing | Clamp for product of local modifiers (`M_local`). |
| `modifier_bounds.global_min/global_max` | num | pricing | Clamp for `M_global`. |
| `modifier_bounds.regional_min/regional_max` | num | pricing | Clamp for sum of regional modifiers + jitter (`A_regional`). |

All fields are read directly; a missing or misspelled field is not caught at load and fails as a Lua error
(arithmetic on nil) the first time the price is computed. Tune with `replace` only.

### 3.3 Stations and markets (mostly Not wired)

There is no market config file yet. What exists:

| Thing | Where | Extensible? |
|---|---|---|
| Station id | `sb2_market` object parameter `sb2_station_id` (string); else derived from `world.id()`. Characters outside `[A-Za-z0-9_-]` become `_`. | Yes: place the object with a parameter, or ship an object that sets it. One station = one world in v0.1. |
| System key | `system_<x>_<y>_<z>` from celestial coordinates (`sb2_station.systemKey`). | Fixed format. |
| Station record in universe state | `world_coords`, `system_key`, `home_race`, `exports` (list of categories), `export_items` (category -> list of item ids), passed to `sb2_trade_flow.registerStation`. | **Wired** (M7, PR #14): a registration without `exports` gets 2 categories (plus each `export_bonus_categories` entry by its chance) assigned deterministically from the world seed (`sb2_trade_flow.assignExports`, `exports_source = "assigned"`); explicit exports are kept (`"explicit"`). There is no JSON source for per-station exports yet. |
| `station_specialization` local modifier | Always `1.0` in `sb2_market_state.ensureItem`. | **Not wired**: nothing sets it yet. |
| Base price | Passed in by the caller (merchant hook, M6). SB2 never rewrites FU prices. | Not configurable in SB2. |

### 3.4 Factions: `sb2_factions.config` (Provisional, no dedicated validator)

| Field | Type | Meaning |
|---|---|---|
| `schema_version` | int | Keep `1`. |
| `weights.w_trade` / `w_military` / `w_population` | num | Daily influence change per unit of trade presence / military presence / population penalty. |
| `thresholds.sphere_threshold` | num 0..1 | Influence needed to own a station's sphere. |
| `thresholds.hunger_threshold` | num 0..1 | Hunger above this drives aggression (R3). |
| `thresholds.blockade_threshold` | int | Aggression at which a faction looks for a blockade target (R4). |
| `thresholds.aggression_cap` | int | Aggression never rises above this. |
| `thresholds.max_war_days` | int | War ends after this many days (R1). |
| `thresholds.peace_cooldown_days` | int, optional | Truce after a peace: no new aggression (R3) and no new war against that faction. |
| `thresholds.blockade_days` | int | Blockade duration. |
| `thresholds.neighbour_distance` | num | Chebyshev X/Y distance counted as "neighbouring system". |
| `thresholds.population_penalty_after_days` | int | Blockade age after which the sphere owner loses influence. |
| `effects.blockade_price_modifier` | num | Regional price modifier of a blockade (`0.30` = +30%). Used by `sb2_faction_state.toModifiers` and the faction view. |
| `effects.war_global_modifier` | num | Global price multiplier during a war (`1.05`). Same users. |
| `factions` | map faction id -> faction | See below. |
| `initial_influence_by_race` | num 0..1 | Influence a faction gets on a newly seen station whose race is in its `home_races`. |

Faction entry:

| Field | Type | Required | Meaning |
|---|---|---|---|
| `name_key` | str | yes | i18n key of the display name. Convention `faction.<id>`; add it to **every** language pack. |
| `home_races` | list of str | yes in practice | Species ids whose stations seed this faction's influence. If two factions claim the same race, the alphabetically first faction id wins. A faction with no matching race never gains a foothold in v0.1. |
| `color` | `[r, g, b]` | yes for the galaxy map | Territory colour in the navigation console map (`sb2_map_layers.factionColors`); a faction without it makes the map layer fail with `map: faction has no color`. Optional `map_fill` / `map_edge` override the derived fill and border colours. |

Faction id rules: lowercase letters and digits, **no underscores** (labels are built as `blockade_<id>` and
`war_<a>_<b>`, and the UI's label fallback splits on the last `_`). Ids are also the deterministic tie-break order
everywhere (rule evaluation, race lookup, sphere ties).

The faction list is reconciled with the saved faction state on load and at the start of every day
(`sb2_faction_state.reconcile`, KI-008): a faction added by a patch gets a default record, a faction whose entry
disappears becomes `retired` (its wars and blockades end, history stays), and a retired faction that comes back is
reactivated. Faction ids may not start with `@` (reserved for the player company, section 3.15).

### 3.5 Faction rules (code, not data)

The v0.1 faction AI is a fixed decision tree in `sb2_faction_rules.lua`; you tune it only through the
`thresholds` and `weights` above. Per day, influence is updated first, then each faction (in faction id order)
takes the first rule that applies, evaluated in the order **R1, R2, R4, R3, R5, R6** (`docs/influence-system.md` 2.3):

| Rule | Condition | Action |
|---|---|---|
| R1 | at war and `war_days >= max_war_days` | PEACE (blockades of both sides end, aggression 0) |
| R2 | at war | CONTINUE_WAR (blockade / keep blockading the enemy's busiest station) |
| R4 | `aggression >= blockade_threshold` and a target exists | BLOCKADE (busiest rival-sphere station in own or neighbouring system; war if the victim's influence there `>= sphere_threshold`) |
| R3 | `hunger > hunger_threshold` and `aggression < aggression_cap` | RAISE_AGGRESSION (+1) |
| R5 | `aggression > 0` and `hunger <= hunger_threshold` | CALM_DOWN (-1) |
| R6 | otherwise | HOLD |

R4 is checked before R3 on purpose: otherwise a hungry faction climbs to `aggression_cap` and `blockade_threshold`
never matters. Keep `blockade_threshold <= aggression_cap`, or R4 can never fire. Rule texts shown in the UI are the
keys `faction.rule.R1`..`R6` and `faction.action.<TYPE>`. New rules or personalities are not data-driven (v0.5 utility
AI, v1.0 personalities).

### 3.6 Faction price effects: `sb2_faction_economy.config` (Provisional)

Turns blockades and wars into price events with a translatable reason. Validated by `validateConfig`, which also
requires `sb2_factions.config` to have `factions` and `thresholds.max_war_days`.

| Field | Type | Rules / error |
|---|---|---|
| `schema_version` | int | Must be `1`. |
| `ledger_retention_days` | num `>= 0` | How long applied events are remembered per station (idempotency). |
| `effects` | map | Keys must be `blockade` or `war`; any other key fails with `effect '<id>' has no implementation`. |
| `effects.<id>.enabled` | bool | |
| `effects.<id>.event_type` | str | `regional_event` (additive, `A_regional`) or `global_event` (multiplicative, `M_global`). |
| `effects.<id>.scope` | str | `system` (stations in the blockaded system) or `all` (every known station). |
| `effects.<id>.magnitude` | num | `0.30` regional = +30%; `1.05` global = x1.05. |
| `effects.<id>.categories` | non-empty list of str | Economy categories hit, or `["*"]` for all. |
| `effects.<id>.label_prefix` | non-empty str | Modifier label becomes `<prefix>_<faction>` or `<prefix>_<a>_<b>`. |
| `effects.<id>.reason_key` | non-empty str | i18n key of the reason text; must exist in all language packs. |
| `effects.<id>.reason_params` | list of str | Each one of `faction`, `faction_a`, `faction_b`, `system`; filled in order into the reason's `%s`. Faction params are translated via the faction's `name_key`. |

Both this file and `sb2_factions.config` `effects` carry a blockade/war magnitude: the station step uses the
factions config value, this hook path uses its own, and both write the same label. **Patch both consistently**
(they will be unified before v0.5).

### 3.7 Faction view (terminal "Factions" tab): `sb2_faction_view.config` (Provisional)

| Field | Rules |
|---|---|
| `schema_version` | Must be `1`. |
| `limits.max_system_rows` / `max_blockade_rows` / `max_war_rows` / `max_shares_per_row` | Integers `>= 1`. |
| `contested.min_share` (`> 0`), `contested.max_margin` (`>= 0`) | A system is "contested" if the runner-up has at least `min_share` and is within `max_margin` of the leader. |
| `sort.systems` | `contested_first` or `key`. |
| `list_separator` | String. |
| `text_keys.*` | All ten keys required (`system_controlled`, `system_contested`, `system_neutral`, `system_blockaded`, `blockade_row`, `blockade_reason`, `blockade_no_cause`, `war_row`, `war_reason`, `hidden_more`); values are i18n keys. Keep the `%` placeholders of the texts you point to. |

### 3.8 Convoys: `sb2_trade_flow.config` (Provisional)

Validated by `sb2_trade_flow.validateConfig`: `schema_version` must be `1`, and every field below must be a number
`>=` its minimum (`trade flow config: '<name>' must be a number >= <min>`).

| Field | Min | Meaning |
|---|---|---|
| `max_departures_per_day` | 1 | Base number of new convoys per economy day (galaxy-wide). |
| `stations_per_departure` | 1 | Optional: one departure per this many known stations (rounded up), never below the base. |
| `max_departures_cap` | base | Upper bound of the scaled departures; required together with `stations_per_departure`. |
| `max_route_distance` | 0 | Max Chebyshev X/Y distance of a route; stations without coordinates count as exactly this far. |
| `max_targets_per_source` | 1 | Candidate destinations per (source, category). |
| `distance_per_day` | 0.0001 | Travel speed; `arrive = depart + 1 + floor(dist / distance_per_day)`. |
| `base_magnitude` | 0 | Price effect per convoy; scaled by destination demand `x[0.5, 1.5]`. Departure raises the source price, arrival lowers the destination price. |
| `blockade_delay_days` | 0 | Extra days if a foreign blockade sits on source or destination system. |
| `blockade_magnitude_factor` | 0 | Magnitude multiplier for a blockaded convoy. |
| `retention_days` | 0 | How long arrived convoys stay in state. |
| `max_active_convoys` | 1 | Hard cap on convoys en route (arrived history does not count). |
| `max_inbox_per_station` | 1 | Pending events for an unloaded station; oldest dropped (logged). |
| `items_per_convoy` | 1 | Items a convoy carries (also the cap for the `item_overrides` fallback). |
| `presence_window_days` | 1 | Window for a faction's trade presence (feeds influence). |

**Wired** (M7, PR #14) on the universe host (engine fork). Without the universe host (vanilla / S-B player host)
convoys do not run.

### 3.9 Day step: `sb2_economy_day.config` (Internal)

`food_category` (which category drives faction hunger), `food_availability_divisor`, `faction_event_retention_days`,
`max_hook_events_per_day`, `max_hook_inbox_per_station`, `faction_state_key`, `faction_state_type`. Validated
(`schema_version` 1, numbers above minimums, non-empty strings). Only `food_category` is meaningful to extension
mods (if you replace FU's food with another category); do not touch the storage keys.

### 3.10 UI texts and language packs (Provisional)

`sb2_i18n.config`:

| Field | Meaning |
|---|---|
| `default_language` | `en`. Fallback for missing keys. |
| `languages` | Ordered list; the terminal's language button cycles through it. |
| `pack_path` | `/configs/lang/%s.config`. |
| `player_property` | Player property that stores the chosen language. |

Language pack `/configs/lang/<lang>.config`:

| Field | Rules |
|---|---|
| `schema_version` | Number (keep `1`). |
| `language` | Must equal the file's language code, else `language pack <path> has language='<x>', expected '<lang>'`. |
| `name` | Display name in the language button. |
| `strings` | Map key -> text. Texts may contain `string.format` placeholders (`%s`, `%d`); the code passes a fixed number of arguments per key, keep them. |

**Add a text:** `add` `/strings/<key>` to **en, sk and cs**. Missing in the active language -> English text;
missing in English too -> the raw key is shown and a `[SB2_I18N] missing translation key` warning is logged once
(visible, never silently blank).

**Add a language:** ship `configs/lang/<code>.config` (a new file, not a patch) containing every key from
`en.config`, and patch `sb2_i18n.config` with `{ "op": "add", "path": "/languages/-", "value": "<code>" }`.

How parity is enforced: SB2's own test `mod/tests/sb2_i18n_test.lua` discovers every pack in `mod/configs/lang/`
and checks identical keys, non-empty values and identical format placeholders (KI-009); it runs only in the SB2 repo
(`python3 tools/run_lua_tests.py`) against SB2's own configs. It does **not** see your extension. Checking that your keys
exist in all packs is your job (see the test plan in 7.2).

Key prefixes in use: `market.*`, `reason.*` (price reason labels; a modifier label `foo_bar` falls back to
`reason.foo` + the faction name), `faction.<id>`, `faction.rule.*`, `faction.action.*`, `faction_econ.*`,
`factionview.*`, `factionpanel.*`. Prefix your own new keys (e.g. `yourmod.*`) so they cannot collide.

### 3.11 Dependencies: `sb2_dependencies.config` (Internal)

`dependencies[]` with `id`, `any_of_assets` (non-empty), `hint`. You may `add` an entry if your extension needs SB2 to
refuse to start without some other mod, but prefer your own check; do not remove FU's entry.

### 3.12 Industrial chains: `sb2_chains_rules.config` and `sb2_chains.config` (Provisional)

A price change of an input travels to the product of the FU recipe on the same station
(`docs/industrial-chains.md`).

- `sb2_chains_rules.config` (schema 1, hand-written, patch it): `enabled`, `pass_through.default` and
  `pass_through.role.<role>.<category>` (each < 1), `chain_bounds`, `category_chains[] {out, in, draw}` (production
  of `out` needs and consumes `in`), `supply {low, full, floor}` (production is at `floor` below availability `low`,
  full from `full` on), `roles.<name>.when_exports` + `role_order`, `anti_exploit.guard`, `events`
  (`cut_threshold`, `end_threshold`, `chain_events_per_day`), `sentinel_drift_threshold`, `generator.*`.
  A bad value or an unknown category is a load error.
- `sb2_chains.config` (schema 1) is **generated** by `tools/gen_chains.py --fu <dir> --vanilla <dir>` from the
  items of `sb2_economy_tags.config` and the FU/vanilla recipes. Do not edit it. An extension that tracks new items
  (or ships new recipes) has to regenerate it; `--check` fails when it is stale. If more than 20 % of its 20
  sentinel recipes differ from the running game, chains switch off and the terminal says so.

### `/configs/sb2_contracts.config` (delivery contracts)

`schema_version` must be `1`; the file is validated when the universe host starts, a mistake names the field, turns contracts off and leaves the rest of the economy running.

| Field | Meaning |
|---|---|
| `limits` | open contracts per galaxy / station, cooldown days, state size cap, retention, dedupe ring |
| `claims` | reservation time (seconds), limits per player / claim, client retry intervals, outbox size |
| `templates.<id>` | `enabled`, `priority`, `trigger`, `categories`, `quantity`, `reward`, `duration_days`, `effects`, `hide_at_station_merchants`, `severity` |
| `trigger.type` | `shortage` (`max_level`: availability at or below it), `blockade` (`min_event_days`), `war` (reserved, cannot be enabled) |

A new template is a JSON patch (`add /templates/<id>`) plus the key `contract.title.<id>` in your language packs. Items come from `sb2_economy_tags.config` `item_overrides`; the reward is the FU item price times a factor, capped by `reward.max_base_multiple`.

With the sb2 engine (fork F15) a merchant of a station with open contracts gets a window button: the merchant hook adds `scriptPaneButton = { caption, pane, count }` to the interact data, pointing at `/interface/scripted/sb2_jobs/sb2_jobs.config` (the job board of the station). If your merchant already sets `scriptPaneButton`, yours is kept and no contracts button is added.

### `/configs/sb2_reputation.config` (player faction reputation, Provisional)

`schema_version` must be `1`. The file is validated when the universe host starts (and by merchants); a mistake names the field and turns reputation off, the rest of the economy keeps running.

| Field | Meaning |
|---|---|
| `enabled` | master switch |
| `scale` | `min`, `max`, `start`, `start_home_race` (added once for the faction of the player's race) |
| `tiers` | sorted, contiguous `{ id, min, max }` covering the scale; names are `rep.tier.<id>` in the language packs |
| `tier_hysteresis`, `tier_gain_mult` | margin before a tier is lost; multiplier of positive changes per tier |
| `decay` | `grace_days`, `positive_pct`, `negative_pct`, `min_step` (per economy day, never across 0) |
| `party`, `daily_positive_cap` | share given to other active players; cap of positive points per faction and day |
| `sources.<id>` | pixels per point, points, daily caps and `ceiling` of `trade`, `strategic_sale`, `blockade_run`, `contract` (`by_template`), `bounty_contract`, `amnesty`; unknown ids are ignored |
| `strategic` | economy `categories` and item `item_tags` that count as strategic goods |
| `effects` | `price` (buy surcharge per tier, sell moves the opposite way), `max_sell_ratio`, `refuse_all`, `refuse_strategic`, `contract_claim_min_tier`, `contract_bonus` |
| `limits` | history per player, dedupe ring, trade ledger keys, players, state size |

State lives in the universe mod storage key `sb2_reputation_state`; a damaged or unknown state disables reputation and is never overwritten.

### 3.13 Contraband and customs: `sb2_contraband.config` and `sb2_smuggling.config` (Provisional)

Smuggling phase A (`docs/smuggling.md`). Both are validated when the universe host starts
(`sb2_contraband.validate`, `validateSmuggling`); a mistake names the field and turns customs off.

- `sb2_contraband.config` (schema 1, data): `lists.<id> = { reason, items[] | currencies[] }` (reason is an i18n key),
  `default_rules` (list references `@<list>` that apply at every faction), `factions.<faction id> = { customs = { base },
  rules = [...] }`, `currency_prices`, and `dynamic.war_regime` (`categories`, item `tags`, `exempt_rarities`,
  `exempt_min_tier`, `reason`). **Add contraband:** `add` a list under `/lists/<id>` plus its `reason` key in every
  language pack, then reference it from `/default_rules/-` or `/factions/<id>/rules/-`.
- `sb2_smuggling.config` (schema 1, balance): `customs` (inspection odds, modifiers, fines), `notoriety` (tiers,
  hysteresis, decay, gains), `limits`. Tune with `replace`.

### 3.14 Trading company: `sb2_company.config` (Provisional)

Company phase C1 (`docs/trading-company.md`). Schema 1, validated by `sb2_company.validateConfig` (numbers in ranges,
`op_ring` 64..4096). Blocks: `company` (name length, founding fee, members, invites), `treasury` (operation and
balance caps, withdraw limits, tithe range, `op_ring`, retries), `ledger` (segment sizes), `emblems`, `colors`,
`max_company_events_per_day`. Emblem and colour ids need `company.emblem.<id>` / `company.color.<id>` texts. Lower
`op_ring` only with care: it is the dedupe horizon for retried money operations (`KNOWN_ISSUES.md` KI-042).

### 3.15 Player power: `sb2_power.config` (Provisional)

Player Power P0 (`docs/player-power.md`): company influence `@co`, station takeover, territory income/upkeep.
Schema 1, validated by `sb2_power_config.validate`. Blocks: `influence` (sources and daily caps), `takeover`
(`threshold`, `margin`, `days`, `loss_threshold`, `loss_days`, `consolidation_days`, `untakeable`), `station`
(income, upkeep and its growth, facility roles), `tiers[] { id, p, quadrants }`, `tier_hysteresis`, `milestones`,
`ui`. The validator refuses `loss_threshold >= threshold`. Faction ids in other configs may not start with `@`
(reserved for power keys).

### 3.16 Terraforming: `sb2_terraform.config` (Provisional) and `sb2_terraform_effects.config` (generated)

`docs/terraforming.md` T0 (scanner) and T1 (stabilisation). `sb2_terraform.config` (schema 1, hand-written):
`axes`, `ladders` (FU hazard ladders), `goals`, `gates`, `processors`, `project`, `effect_rules`,
`untouchable_prefixes`, `excluded_planet_types`, `biome_defaults`, `size_mult`, `planet_type_names`; validated by
`sb2_terraform.validate`. `sb2_terraform_effects.config` is **generated** by `tools/gen_terraform.py` from FU status
effects and `untouchable_prefixes` (`--check` fails when stale); do not edit it. At runtime only its `effects` map
counts: an `untouchable` effect is never removed by stabilisation and blocks it, and an effect missing from the map
blocks stabilisation with an "unknown effect (FU update?)" notice. An extension that adds a hazard effect patches
`/effects/<name>` (`{ "axis", "family", "value", "path" }` or `{ "untouchable": true }`). The project state lives in
world property `sb2_tf` (`v = 1`).

### 3.17 Grid, fluid and field objects (fork only, Provisional)

| Config | What | Notes |
|---|---|---|
| `sb2_grid.config` | Full copy of the fork's F17 defaults with `enabled: true` and `fu_fupower_sha256` | The FU shim is installed only when FU `fupower.lua` matches the hash; after an FU update the grid stays off until the hash is updated. |
| `sb2_grid_monitor.config` | Journal thresholds of the grid monitor (`events`) | Per-world limits. |
| `sb2_fluid.config` | Full copy of the fork's F19 defaults with `enabled: true` | Pipe tier rates, limits per network/world. |
| `sb2_fluid_objects.config` | `items` (liquid item -> fluid name), `no_release`, `port.units_per_second`, `outlet.units_per_second`, `outlet.max_level` | **Add a liquid:** `add /items/<item>` with the liquid name. One item = 1 unit. |
| `sb2_fields.config` | Full copy of the fork's F20 defaults with `enabled: true` | Capacitor, power and size limits. |
| `sb2_field_objects.config` | Field generator radius (`radius_min/max/default/step`), `initial_fraction`, `capacity` | The SB2 generator makes circles only. |
| `sb2_environment.config.patch` | Turns the fork's F47 gate on (`/enabled` = true) | A patch, because the fork owns `/configs/sb2_environment.config`. |

| `sb2_content.config`, `sb2_presence.config`, `sb2_items.config` | Content C1 (`docs/content-v05.md`): parts on/off, faction NPC slots and caps, reactions, flag images; item classes, documents, medals, books | Provisional, `schema_version` 1. |

The fork's F48 gate (`/configs/sb2_world_conversion.config`) is not patched: SB2 does not use world conversion yet.

### 3.18 Other configs (Provisional unless noted)

| Config | Feature | Notes |
|---|---|---|
| `sb2_escort.config` | Convoy raid risk and losses (`docs/convoy-escort.md` phase A) | `enabled`, `losses.enabled`, `risk` (war, blockade, cap). |
| `sb2_almanac.config` | 3-day forecast, Outlook tab (`docs/galactic-almanac.md`) | `slice_ms` (budget per slice), `horizon_days`, thresholds, `limits`. Raising `slice_ms` raises the per-tick cost. |
| `sb2_map.config` | Galaxy map layers (`docs/galaxy-map.md`) | `available_phase`, cell size, contested thresholds, tooltip rows. |
| `sb2_gossip.config` | Station gossip summary (`docs/station-gossip.md`) | Event `types` and selection limits. |
| `sb2_event_types.config` | Event log types | A new type needs its text keys in every language pack; changing existing types is Internal. |
| `sb2_supply.config` | Availability signal per category | Consumption/production per category, recovery. Balance-sensitive (`KNOWN_ISSUES.md` KI-056). |
| `sb2_auto_station.config` | Which worlds register as stations without a terminal | `allowed_world_kinds`, `persistent_instances`, caps. |
| `sb2_bosses.config`, `sb2_boss_registry.config`, `sb2_bounty.config` | Summonable bosses, boss registry, bounty integration | See `docs/bosses.md`, `docs/bounty-integration.md`. |
| `sb2_merchants.config`, `sb2_trade.config` | Merchant hook display, trade report caps | Mostly Internal; colours and `max_reason_lines` are safe to tune. |
| `sb2_host.config`, `sb2_event_log.config`, `sb2_economy_day.config` | Host protocol, log storage, day step | **Internal**: storage keys, protocol versions and size budgets. |

Sector names (`docs/named-sectors.md`) are a design only; there is no sector config yet.

## 4. Quick map: what to patch for common goals

| Goal | Patch |
|---|---|
| Track an extra FU/vanilla item | `sb2_economy_tags.config` `/item_overrides/<item>` |
| New economy category | `sb2_economy_tags.config` `/tracked_fu_tags/-` + `/category_defaults/<cat>`, lang `market.cat.<cat>` |
| Softer/harder player price impact | `sb2_economy.config` `impact_coefficient`, `player_pressure_cap` |
| New faction | `sb2_factions.config` `/factions/<id>` + lang `faction.<id>` in en/sk/cs (new universes only, section 8) |
| More aggressive factions | `sb2_factions.config` `thresholds.hunger_threshold`, `blockade_threshold` |
| Stronger blockades | `sb2_factions.config` `effects.blockade_price_modifier` **and** `sb2_faction_economy.config` `effects.blockade.magnitude` |
| Weaker or no price chains | `sb2_chains_rules.config` `pass_through`, `chain_bounds`, `enabled` |
| Blockade only affects some goods | `sb2_faction_economy.config` `effects.blockade.categories` |
| More convoys | `sb2_trade_flow.config` `stations_per_departure`, `max_departures_cap`, `max_active_convoys` |
| New contraband list | `sb2_contraband.config` `/lists/<id>` + rule reference, lang reason key |
| Slower/faster station takeover | `sb2_power.config` `influence.*`, `takeover.*` |
| Pipe a new FU liquid | `sb2_fluid_objects.config` `/items/<item>` |
| Keep a status effect out of terraforming | `sb2_terraform_effects.config` `/effects/<name>` = `{ "untouchable": true }` |

## 5. schema_version and migrations

**Configs.** Every SB2 config has `schema_version`. Validated configs (`sb2_economy_tags`, `sb2_trade_flow`,
`sb2_faction_economy`, `sb2_faction_view`, `sb2_economy_day`) require exactly `1` and refuse to load otherwise; the
rest require a number. An SB2 release that changes a config's shape will bump its `schema_version`. A patch written
for the old shape then either fails to apply (missing path, logged by the engine) or produces a config that SB2's
validator rejects with an `[SB2] ...` error. That is intended: **no silent failures**. Never patch
`schema_version` yourself; if you need to guard against a future shape, put a
`{ "op": "test", "path": "/schema_version", "value": 1 }` first in your patch so it fails as a whole on a new version.

**Persistent state** (saved in world/player properties; you should not write into it):

| State type | Current version | Key / where |
|---|---|---|
| `market_state` | 3 (v3 added price history) | `sb2_market_state_<station_id>` |
| `economy_global` (universe, trade flow) | 2 | mod storage `sb2_economy_global` |
| `faction_state` | 1 | `sb2_faction_state` |
| event log | 1 | mod storage `sb2_event_log` + segments (own mod `sb2_history` without F34) |
| reputation | 1 | mod storage `sb2_reputation_state` |
| contracts | 1 | mod storage `sb2_contract_state` |
| bounty | 1 | mod storage `sb2_bounty_state` |
| smuggling | 1 | mod storage `sb2_smuggling_state` |
| company | 1 | mod storage `sb2_company_state` + ledger segments; player outbox in a player property |
| player power | 1 | mod storage `sb2_power_state` |
| terraform project | `v = 1` | world property `sb2_tf` |
| engine-side (fork) | versioned in C++ | world metadata `sb2Environment` (F47), `sb2Conversion` (F48); object `sb2_grid`, `sb2_fluid_state` |

Every one of them refuses an unknown or newer version (fail closed, P0 message) instead of overwriting it.

On load, `sb2_migrations.migrate` runs:
- same version: load as is;
- older: back up the raw state to `<key>_bak_v<old>` first (abort if the backup fails), then apply registered
  migrations one version at a time; each must set `schema_version = v + 1`; history goes to `migration_history`;
- newer than this SB2 supports: error `P0: <type> state has schema v<N> but this mod supports v<M>. Not loading, backup untouched.`;
- missing `schema_version` or a missing migration step: error, nothing is loaded.

`sb2_migrations.register` is not a public hook for third parties before v1.0. If your extension needs its own saved
data, store it under your own property key with your own `schema_version`, never as extra fields inside SB2 states.

## 6. Performance budget and things not to do

SB2's hard cap is **< 1 ms per entity tick**. Nothing in SB2 runs per frame: pricing is recomputed on events and on
station load, factions and convoys run once per economy day. Your data changes the cost of those cold paths, so:

- Keep `item_overrides` to items you actually want tracked. Every tracked item is recomputed per station step and
  per player transaction; thousands of overrides make every station load slower.
- Keep the caps meaningful: `max_active_convoys`, `max_departures_per_day`, `max_targets_per_source`,
  `max_inbox_per_station`, `max_hook_events_per_day` exist to bound day-tick cost. Raising them by an order of
  magnitude is a performance bug.
- Faction work is O(factions x stations) per day. A handful of extra factions is fine; dozens are not tuned for v0.1.

Do not:
- copy SB2 configs or Lua files into your mod (override instead of patch);
- override or `require` SB2 Lua and call internal functions (no public Lua API until v1.0; names may change);
- write to `sb2_*` world/player properties;
- add per-frame scripts (`scriptDelta` > 0 with `update()`) that poll SB2 state;
- change FU balance (prices, recipes, damage); SB2 itself never does this and extensions should follow suit;
- use underscores in faction ids, or point `item_overrides.category` at a category without `category_defaults`;
- add network calls, telemetry or anything outside the Starbound Lua API.

## 7. Worked example: one commodity and one faction

A tiny extension that tracks vanilla `goldbar` as a refined metal with its own turnover and decay, and adds a
Penguin Mercenaries faction seeded on `penguin` stations. Replace `penguin` with the species id your stations use.
Each file below was checked against the current validators (patched configs pass `sb2_economy_tags.validate`,
`sb2_faction_economy.loadConfig`, `sb2_faction_view.loadConfig`, `sb2_economy_day.buildContext`, a faction day tick,
and resolve `faction.penguin` in all three languages).

```
sb2_example_penguins/
  _metadata
  configs/
    sb2_economy_tags.config.patch
    sb2_factions.config.patch
    lang/
      en.config.patch
      sk.config.patch
      cs.config.patch
```

`_metadata`

```json
{
  "name": "sb2-example-penguins",
  "friendlyName": "Starbound 2.0 - Example Extension (Penguins)",
  "description": "Example extension for Starbound 2.0: one commodity, one faction.",
  "author": "YourName",
  "version": "0.1.0",
  "includes": ["FrackinUniverse", "starbound-2.0"],
  "priority": 10000
}
```

`configs/sb2_economy_tags.config.patch` (category `refined_metal` exists in SB2; `jitter_amplitude` falls back to
the category's `0.04`)

```json
[
  { "op": "add", "path": "/item_overrides/goldbar",
    "value": { "category": "refined_metal", "daily_turnover_baseline": 60, "decay_factor": 0.92 } }
]
```

`configs/sb2_factions.config.patch`

```json
[
  { "op": "add", "path": "/factions/penguin",
    "value": { "name_key": "faction.penguin", "color": [70, 90, 140], "home_races": ["penguin"] } }
]
```

`configs/lang/en.config.patch`

```json
[
  { "op": "add", "path": "/strings/faction.penguin", "value": "Penguin Mercenaries" }
]
```

`configs/lang/sk.config.patch`

```json
[
  { "op": "add", "path": "/strings/faction.penguin", "value": "Tučniacki žoldnieri" }
]
```

`configs/lang/cs.config.patch`

```json
[
  { "op": "add", "path": "/strings/faction.penguin", "value": "Tučňáčí žoldáci" }
]
```

### 7.1 What you will see in v0.1

- `goldbar` appears in the `sb2_market` terminal after an admin uses **Seed demo** (demo base price 10), filtered
  under "metal", and gets economy prices at merchants of registered stations (merchant hook, M6).
- The Penguin faction is added to new and existing faction states (reconcile). It gains influence only on stations
  whose race is in its `home_races`; faction rules run on the universe host (engine fork).

### 7.2 Test plan for an extension

1. Start the game with FU + SB2 + your mod; `starbound.log` has no patch errors and no `[SB2]` errors.
2. `/admin`, `/spawnitem sb2_market`, place it, open it, press Seed demo: no error, your item is listed with
   the expected category.
3. Cycle the language button through EN/SK/CS: none of your keys shows up as a raw key, and the log has no
   `[SB2_I18N] missing translation key` warning for them.
4. Remove your mod and repeat step 2 on a fresh world: SB2 still starts (your mod did not replace SB2 files).
5. If you changed pricing numbers: after Seed demo, check that the breakdown columns and reason lines look sane
   (real buy/sell effects need the merchant hook, M6).

## 8. Not yet extensible

Plainly, what a modder cannot change through data in v0.1:

| Area | Limitation |
|---|---|
| Faction AI | Decision tree R1..R6 is Lua code; only thresholds/weights are data. No personalities or new actions (v0.5/v1.0). |
| Faction effects | Only `blockade` and `war` effects exist; new effect ids are rejected. Blockade/war magnitudes are duplicated in `sb2_factions.config` and `sb2_faction_economy.config`. |
| Faction config validation | `sb2_factions.config` has no validator of its own; malformed entries surface later as errors in the faction view or economy hook. |
| Terminal category filters | The seven filter buttons (all, ore, food, fuel, metal, medicine, advanced) and their callbacks are hardcoded in `sb2_market_pane.config` / `sb2_market_pane.lua`. A new category is visible only under "all". |
| Terminal layout | Column formats and widgets are in the pane config and are not a supported extension point. |
| Station data | Exports, export items, home race and specialization have no JSON source; `station_specialization` is always 1.0. |
| Day tick | The universe day host runs only on the engine fork (F2). On vanilla / with the S-B player host convoys, faction rules, contracts, reputation, customs, company and power do not run. |
| Company and power | Company actions are not simulated in the 3-day forecast. No warehouses (C2), no fleet, quadrants or NPC reactions (power P1+). |
| Terraforming | Stabilisation only (T1); no biome conversion (T2/T3, would use F48), no colony charter. |
| Event types | Market events are limited to `trade_flow_departure`, `trade_flow_arrival`, `regional_event`, `global_event`; anything else raises `unknown pending event type`. |
| Lua API | No public Lua hooks for third parties before v1.0. Module functions marked "stable" in source comments are stable for SB2's own code, not yet a promise to extensions. |
| Sector names | Design only (`docs/named-sectors.md`); no config or runtime yet. |

## 9. Lua surfaces marked "Public API (stable)"

SB2 modules mark functions with `-- Public API (stable)` (or "stable API") and helpers with `-- Internal`. In v0.1
to v0.5 "stable" means: other SB2 modules may depend on it and it changes only with its callers and tests in the same
PR. It is **not yet a promise to third parties** (public Lua hooks are v1.0); `require` them at your own risk and pin
an SB2 version. Every module loads both as `require("/scripts/sb2_x.lua")` (registers a global) and standalone
`require("sb2_x")`. About 120 files in `mod/scripts/` carry such marks (`grep -rn "Public API (stable)" mod/scripts`);
the ones most useful to an extension:

| Area | Module: stable functions |
|---|---|
| Config and texts | `sb2_config`: `load(path)`, `clearCache`; `sb2_i18n`: `t(key, ...)`, `plural`, `getLanguage`, `setLanguage`, `languages`, `section` |
| Utilities | `sb2_util`: `clamp`, `round`, `deepCopy`, `require`, `sortedKeys`, `isSequence`, `truncateUtf8`; `sb2_prng`: `hash`, `new` (`next`, `nextInt`, `nextRange`, `jitter`, `getState`/`setState`); `sb2_budget`: `new`, `cut`, `copy`, `tick` (coroutine slices) |
| Economy (pure) | `sb2_economy_tags`: `validate`, `resolveCategory`, `getItemParams`; `sb2_pricing`: `computePrice`, `applyPlayerPressure`, `decay`, `topReasons`; `sb2_supply`: `level`, `priceFactor`, ...; `sb2_chains`: `roleOf`, `passThrough`, ... |
| Persistence | `sb2_storage`: memory / world property / player property / sectioned backends, `normalizeLoaded`, `checkSaveable`; `sb2_migrations`: `migrate` (`register` stays SB2-only before v1.0) |
| Factions | `sb2_faction_state`: `isActive`, `activeIds`, `sphereOwner`, `reconcile`, ...; `sb2_faction_rules`: `evaluate`, `applyExternal`, `dayTick` |
| Company (for Player Power) | `sb2_company`: `exists(state)`, `id`, `name`, `members`, `isMember`; host (`universeHost.company`): `credit(amount_px, kind, ref, note [, actor])`, `debit(...)` -> `ok, err, info`, idempotent by `(kind, ref)` |
| Contraband | `sb2_contraband`: `load`, `listFor`, `match`, `candidates`, `hasCustoms` |
| Terraforming (pure) | `sb2_terraform`: `assess`, `estimate`, `habitability`, `vector`; `sb2_tf_engine`: `check`, `environment`, `apply`, `revert` (F47 wrapper) |
| Event log | `sb2_event_log`: `textKey`, `formatArgs`, log object (`get`, `count`, ...); writing events is host-only |

Never write SB2's mod storage keys or `sb2_*` properties directly; go through the universe host messages
(`sb2_host_protocol`) or the functions above.

## 10. Engine Lua APIs added by the SB2 fork

These exist only on the OpenStarbound fork (`docs/engine-fork.md` section 3). Always feature-detect
(`if root.modStorageLimit then`, `if world.setAirless then`, `if world.setEntitiesDormant then`, `if world.dungeonSites then`, `if forceField and forceField.available() then`); SB2's
own objects explain in their panes why they do nothing on another engine. Several rows ship **off** in the fork and
are switched on by an SB2 config (section 3.17). Reference docs live in the fork repo under `doc/lua/openstarbound/`
(locally `C:/Users/rasti/openstarbound/doc/lua/openstarbound/`).

| Row | API | Contexts | Gate | Doc |
|---|---|---|---|---|
| F14 | `canvas:setLayer`, `setLayerTransform`, `setLayerVisible`, `removeLayer`, `layerNames`, `layerStats`, `drawLayer` (retained canvas layers, spec `v = 1`, hard limits raise errors) | client panes | always on | [canvaslayers.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/canvaslayers.md) |
| F17 | `powerGrid.*`: `available`, `classes`, `networkInfo`, `networks`, `stats`, `setClass`, node API (`register`, ...), `fuelConsumed`; `sb.sha256` for the FU shim hash guard | object scripts (server), world server scripts | `/configs/sb2_grid.config` `enabled` (SB2 turns it on) | [powergrid.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/powergrid.md) |
| F19 | `fluidGrid.*`: `available`, `networkInfo`, `networks`, `nodeAt`, `stats`, `tierRates`, node API (`register`, `push`, `pull`, `canPush`, `lastRefusal`, `content`, `setConductive`, ...); scriptless nodes from object parameter `sb2_fluid` | object and world server scripts | `/configs/sb2_fluid.config` | [fluidgrid.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/fluidgrid.md) |
| F20 | `forceField.*`: `create`, `configure`, `setEnabled`, `remove`, `charge`, `setCharge`, `owned`; queries `available`, `status`, `list`, `fieldsAt`, `stats`; owner callback `sb2_fieldEvent(event)` | object scripts (server); queries also world scripts | `/configs/sb2_fields.config` | [forcefield.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/forcefield.md) |
| F34 | `root.modStorageLimit(mod?)`, `root.modStorageUsage(mod?)`; limit 32 MiB per mod by default (`starbound.config` `sb2ModStorageLimitMiB`), atomic writes | any | always on | [root.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/root.md) |
| F42 | `player.saveToDisk()` -> bool: throttled forced player save (max one per 2 s, calls coalesce); `player.save()` only returns JSON | player scripts, script panes | always on | [player.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/player.md) |
| F47 | `world.environmentParameters()`, `setEnvironmentStatusEffects(list)`, `setAirless(bool)`, `setWeatherFromBiome(biome?)`, `resetEnvironment()`, `setCelestialFlag(name, value)` (name must start with `sb2_`); returns `true` or `false, reason` | world server scripts, build permission | `/configs/sb2_environment.config` (SB2 patches it on) | [worldenvironment.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/worldenvironment.md) |
| F48 | `world.queueConversion(spec)`, `world.conversionStatus(id?)`, `world.cancelConversion(id)`: lazy, budgeted conversion of liquids, materials and mods; player-built tiles untouched; irreversible | world server scripts, build permission | `/configs/sb2_world_conversion.config` (off; SB2 does not use it yet) | [worldconversion.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/worldconversion.md) |
| F64 | `world.setEntitiesDormant(ids, dormant, opts?)` -> `{ ok, skipped = {{id, reason}} }` with `opts = { wakeAfter = s (1800, cap 3600), tag, hidden = true }`; `world.isEntityDormant(id)`, `world.dormantEntities(tag?)`, `world.entityDormancy(id)`; query option `includeDormant = true`. A dormant npc/monster is not updated, cannot be hit, is left out of script queries, refuses interaction and entity messages and (hidden) is not sent to clients; state untouched; never saved (awake after any reload or unload) | world server scripts | always on (nothing happens until called) | [entitydormancy.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/entitydormancy.md) |
| F66 | `world.backupWorld(tag)` -> handle, `world.backupStatus(handle)` -> `"pending"` / `"done", path` / `"failed", err`; `universe.backupWorld(worldId, tag)`, `universe.backupStatus`, `universe.listWorldBackups([worldId])`, `universe.restoreWorldBackup(worldId, file)` (only while the world is not loaded, else `nil, "loaded"`; old file kept as `*.pre_restore`), `universe.deleteWorldBackup(file)`; admin `/sb2backup`. Backups in `<storage>/sb2_backups/<worldKey>.<tag>.<timeMs>.world`, never restored automatically | world server scripts (build permission), universe scripts | `/configs/sb2_world_backup.config` (on; `keep_per_world` 5, `max_total_mb` 1024) | [worldbackup.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/worldbackup.md) |
| F68 | `world.dungeonSites()` -> list of `{ name, dungeonId, anchor = {x, y}, bounds = {x0, y0, x1, y1}, protected, source = "recorded" | "legacy", origin, legacy, nameGuess, complete }` sorted by id; `world.dungeonSite(dungeonId)`, `world.dungeonSiteAt(pos)` -> site or nil. Bounds are inclusive, `x0` in `[0, width)`, `x1` may pass the seam. Recorded when dungeons are placed (world template, `placeDungeon` / `enqueuePlacement` with an id); worlds saved before F68 learn `legacy` sites from the sectors they load (no anchor, name guessed, `complete = false`). Id 0 is a real dungeon | world server scripts (read only) | always on | [dungeonsites.md](https://github.com/DonPerinon/openstarbound/blob/sb2/release-main/doc/lua/openstarbound/dungeonsites.md) |

Other fork rows SB2 uses (F1 merchant sell prices, F2 universe scripts, F4 `universe.broadcast`, F9 exports, F12
`entityDeath` hook, F13, F15 merchant script pane button, F16, F18 `/sb2perf`) are listed with their docs in
`docs/engine-fork.md` and the fork's `README-sb2.md`. Known limits of these APIs are in `KNOWN_ISSUES.md`
(KI-048 to KI-053).

## 11. Rule: new content is JSON with a schema version

- New content (commodities, contraband lists, factions, contract templates, effects, liquids, tiers) goes into JSON
  configs, added by RFC 6902 patches; logic stays in Lua. Do not ship Lua to add data.
- Every config and every persistent state has a version (`schema_version` in configs, `schema_version` / `v` /
  `version` in states). Your own extension data needs its own version field from day one and must refuse a version
  it does not know (crash with a clear message rather than silently corrupt a save).
- Use `includes` (not `requires`) in `_metadata`, prefix your identifiers and text keys, and add every new text key
  to every language pack.
