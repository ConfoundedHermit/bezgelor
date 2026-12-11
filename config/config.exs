# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :bezgelor_portal,
  generators: [timestamp_type: :utc_datetime],
  # The Discord invite shown on the website; set at runtime from DISCORD_INVITE_URL
  # (config/runtime.exs). nil hides every Discord link.
  discord_invite_url: nil

# Swoosh mailer configuration
config :bezgelor_portal, BezgelorPortal.Mailer,
  adapter: Swoosh.Adapters.Local

# Hammer rate limiting
config :hammer,
  backend: {Hammer.Backend.ETS, [expiry_ms: 60_000 * 60, cleanup_interval_ms: 60_000 * 10]}

# Cloak vault for encrypting sensitive data (TOTP secrets). It lives in
# bezgelor_db so the portal and the auth server (game 2-Step Verification)
# share it. Generate a key with: :crypto.strong_rand_bytes(32) |> Base.encode64()
config :bezgelor_db, BezgelorDb.Vault,
  ciphers: [
    default: {
      Cloak.Ciphers.AES.GCM,
      tag: "AES.GCM.V1",
      # The fallback is a public dev/test key (32 bytes; the earlier fallback was
      # 31 bytes, which AES-256-GCM refuses). Production must set CLOAK_KEY
      # (config/runtime.exs refuses to start without it).
      key: Base.decode64!(System.get_env("CLOAK_KEY", "YmV6Z2Vsb3ItZGV2LWFuZC10ZXN0LW9ubHkta2V5ISE="))
    }
  ]

# Configure the endpoint
config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: BezgelorPortalWeb.ErrorHTML, json: BezgelorPortalWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: BezgelorPortal.PubSub,
  live_view: [signing_salt: "eKZa3Jmc"]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  bezgelor_portal: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../apps/bezgelor_portal/assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.12",
  bezgelor_portal: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("../apps/bezgelor_portal", __DIR__)
  ]

# Configure Elixir's Logger
# Metadata appears at end with pipe: account (email), char (character name), conn_id (session ID),
# then zone=<zone_id>/<instance_id>, svc=<service>, script=<name> (see BezgelorCore.LogFormatter).
# LOG_FORMAT=json switches to one JSON object per line (config/runtime.exs, docs/observability.md).
# Pipe only shown when metadata exists (via custom formatter)
config :logger, :default_formatter,
  format: {BezgelorCore.LogFormatter, :format},
  metadata: [:account, :char, :conn_id, :zone_id, :instance_id, :service, :script]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Request parameters left out of the logs: passwords, and sign-in and password reset codes.
config :phoenix, :filter_parameters, ["password", "token", "secret"]


config :bezgelor_db,
  ecto_repos: [BezgelorDb.Repo]

# Default database config - overridden per environment
config :bezgelor_db, BezgelorDb.Repo,
  database: System.get_env("POSTGRES_DB", "bezgelor_dev"),
  username: System.get_env("POSTGRES_USER", "bezgelor"),
  password: System.get_env("POSTGRES_PASSWORD", "bezgelor_dev"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  port: String.to_integer(System.get_env("POSTGRES_PORT", "5433")),
  pool_size: 10

# Auth Server (STS) configuration
config :bezgelor_auth,
  host: System.get_env("AUTH_HOST", "0.0.0.0"),
  port: String.to_integer(System.get_env("AUTH_PORT", "6600"))

# Realm Server configuration
config :bezgelor_realm,
  host: System.get_env("REALM_HOST", "0.0.0.0"),
  port: String.to_integer(System.get_env("REALM_PORT", "23115")),
  # Realm info sent to clients
  realm_id: String.to_integer(System.get_env("REALM_ID", "1")),
  realm_name: System.get_env("REALM_NAME", "Bezgelor"),
  # REALM_LABEL_IN_NAME=0 shows the bare name in the realm list (no " - Testing")
  label_in_name: System.get_env("REALM_LABEL_IN_NAME", "1") not in ["0", "false"],
  realm_type: :pve,  # :pve or :pvp
  realm_flags: 0,
  realm_note_text_id: 0

# The gathering tool in the Tool slot is sent as an item visual (WeaponTool), so it shows in the hand
# (BezgelorProtocol.EquippedSlot; designed-values.md, report 1340). false: as NexusForever sends it, not at all.
# GATHERING_TOOL_VISUAL overrides it at the start (config/runtime.exs).
config :bezgelor_protocol, gathering_tool_visual: true

# World Server configuration
config :bezgelor_world,
  # The build environment, for BezgelorWorld.GmGuard (config_env() is not available at run time)
  config_env: config_env(),
  host: System.get_env("WORLD_HOST", "0.0.0.0"),
  port: String.to_integer(System.get_env("WORLD_PORT", "24000")),
  # Public address clients connect to (defaults to 127.0.0.1; an empty or
  # unset WORLD_PUBLIC_ADDRESS must not become an empty address - the realm
  # server would hand the client a blank address and crash on it)
  public_address:
    (case String.trim(System.get_env("WORLD_PUBLIC_ADDRESS", "")) do
       "" -> "127.0.0.1"
       address -> address
     end),
  # Chat moderation log (docs/research/2026-10-11-social.md, "Privacy and retention"):
  # lines are kept this many days and then deleted; 0 logs nothing.
  chat_log_retention_days: String.to_integer(System.get_env("CHAT_LOG_RETENTION_DAYS", "7")),
  # The spatial index behind Zone.Creatures.in_range/5 (BezgelorWorld.Zone.CreatureIndex). Off until it has
  # soaked on vm1: CREATURE_INDEX=on serves queries from it; CREATURE_INDEX_CHECK_EVERY=n checks one query in n
  # against the full walk and logs any mismatch (0 is off; with the index on, 1000 keeps watch at little cost).
  # Both can also be set at run time: /c creature index.
  creature_index: [
    use: System.get_env("CREATURE_INDEX", "off") == "on",
    check_every: String.to_integer(System.get_env("CREATURE_INDEX_CHECK_EVERY", "0"))
  ],
  # The creature tick (Zone.Creatures.tick/4). on looks only at the creatures that can act this tick: the fighters,
  # the autonomous ones and those within aggro reach of a player. off (the default in 1.2.1) walks every creature, as
  # 1.2.0 did. The culled tick is dormant until its equality test is green (see the commit that set this). Read when the server starts (a restart applies a change): CREATURE_TICK_CULL=off is the rollback.
  creature_tick_cull: System.get_env("CREATURE_TICK_CULL", "off") == "on",
  # How far players see each other (BezgelorWorld.Zone.PlayerViews; docs/design/designed-values.md, "Zone lag"): a
  # player is created for another within `range` metres and destroyed for it beyond `forget` (range + 20 unless set),
  # and what is about a player goes to those who have it. On from 1.2.1 at the creature view's 200 m. range: 0.0 is
  # the whole zone, as 1.2.0 did. PLAYER_VIEW_RANGE and PLAYER_FORGET_RANGE override it (config/runtime.exs);
  # PLAYER_VIEW_RANGE=0 is the rollback.
  player_view: [range: 200.0],
  # Channel types that are logged: say 4, yell 5, whisper 6, party 7, zone 9, trade 11,
  # custom 18, nexus 33, account whisper 34. Take 6 and 34 out to keep private messages unlogged.
  chat_log_channels: [4, 5, 6, 7, 9, 11, 18, 33, 34],
  # The in-game store (docs/research/2026-10-12-storefront.md): :paid (the default; the premium
  # currencies and service tokens come only from game master grants) or :free (every price shows
  # as 0 and purchases are granted). Override per environment, or with STOREFRONT_MODE=free
  # (config/runtime.exs).
  storefront_mode: :paid,
  # The joke "Play to Win" store section (docs/design/designed-values.md, "Joke store"): off by
  # default; STOREFRONT_JOKES=1 turns it on (config/runtime.exs). It stays off on production
  # whatever this says (BezgelorWorld.Storefront.Jokes).
  storefront_jokes: false,
  # A player's own ability casts are answered with ServerSpellConfirmCast, which binds the
  # spell object the client made when it sent the cast (docs/research/2026-10-14-spell-lifecycle.md).
  # false: ServerSpellStart, as NexusForever (the client then keeps its own object unbound).
  confirm_own_casts: true,
  # Movement cancels only a Stationary cast (Spell4 propertyFlags 0x40; the client's tooltip
  # calls every other cast "Mobile"). One pressed while running goes off: movement in its first
  # stationary_cast_grace_ms doesn't cancel it, nor does drift within stationary_cast_drift_m
  # (horizontal) of where the caster stood when the grace ended.
  # Designed, to tune (docs/design/designed-values.md, Spells).
  stationary_cast_grace_ms: 1_000,
  stationary_cast_drift_m: 1.0,
  # A player's ServerSpellGo goes out as the cast goes off, so the client plays the swing's
  # weapon trail and sound with its animation; the hits still land after the spell's effect
  # delay (BezgelorWorld.Spell.Caster `go_shift`). true: the Go waits for the delay, as before.
  player_go_waits_for_effect_delay: false,
  # Creatures' hits on players (and players' pets) are multiplied by this (1.0 = unchanged,
  # 2.0 = double). Designed, not retail (BezgelorWorld.Spell.DamageCalculator.creature_scaled/3).
  # CREATURE_DAMAGE_MULTIPLIER overrides it when the server starts (config/runtime.exs).
  creature_damage_multiplier: 1.0,
  # A gathering tool's damage to its nodes, on top of the client's own per-tier figures (1.0 =
  # the client's, BezgelorWorld.Harvest.Tools). GATHERING_TOOL_DAMAGE_MULTIPLIER overrides it
  # when the server starts (config/runtime.exs).
  gathering_tool_damage_multiplier: 1.0,
  # Groups and PvE group finder teams may hold both factions (docs/design/designed-values.md,
  # "Groups"). CROSS_FACTION_GROUPS overrides it when the server starts (config/runtime.exs).
  matching_cross_faction: true,
  # Unscripted creatures cast their listed abilities (creature_abilities.json) in a fight; false:
  # they only auto-attack. CREATURE_ABILITIES overrides it when the server starts (config/runtime.exs).
  creature_abilities: true,
  # The blend bit of the SetRotationFaceUnit a creature is sent when it turns to its target
  # (BezgelorWorld.Zone.CreatureTurn): false, the client snaps the turn in one frame (what 1.1.4
  # sends); true, it sweeps it through the headings between over 0.5 s. Designed
  # (docs/design/designed-values.md). CREATURE_TURN=sweep|snap overrides it at the start
  # (config/runtime.exs); `/c creature turn sweep|snap` switches a running server.
  creature_face_blend: false,
  # An unscripted creature's Tether that names its anchor unit (Loftite Lob's Loftite Tether) places
  # that unit where it lands, and the player is held to it and can destroy it
  # (BezgelorWorld.Zone.TetherAnchors). false: the stopgap of 1.1.5, no creature casts such a tether.
  # CREATURE_TETHER_ANCHORS overrides it at the start (config/runtime.exs); `/c creature tether
  # anchors|stopgap` switches a running server.
  creature_tether_anchors: true,
  # Fall damage (BezgelorWorld.Zone.FallDamage): :off, :log (each fall is logged with what it would
  # cost; nothing is taken) or :on (falls take health and a long one kills; each is logged).
  # FALL_DAMAGE overrides it when the server starts (config/runtime.exs); a GM's /c death fall
  # switches one server until it restarts.
  fall_damage: :on,
  # The Stalker's False Retreat: the marker the first press drops stays where it was dropped, and
  # the second press leaps back to it and knocks down the foes round it, as its tooltip says
  # (BezgelorWorld.Spell.DesignedLinks; how the server finds the marker is designed). false: as in
  # 1.1.5 (the marker follows, the second press does nothing). FALSE_RETREAT_MARKER overrides it at
  # the start (config/runtime.exs).
  false_retreat_marker: true,
  # A hoverboard's flame trail while it moves where the client would be sprinting (Sprint mode out of
  # combat, or the sprint key held); speed and Endurance are unchanged (BezgelorWorld.Zone.BoardTrail).
  # HOVERBOARD_TRAIL overrides it at the start (config/runtime.exs).
  hoverboard_trail: true,
  # A sprint key still held when combat ends sprints again, in Run and Sprint modes (BezgelorWorld.Zone.Mobility,
  # `key`; designed-values.md, report 1304). false: a held key does not sprint again after a fight, as before the
  # change. SPRINT_RESUME_AFTER_COMBAT overrides it at the start (config/runtime.exs).
  sprint_resume_after_combat: true,
  # A combat pet (an Engineer bot) that is out of combat and more than combat_pet_catch_up_distance m from its owner is
  # placed beside the owner (BezgelorWorld.Zone.Pets, CreatureCombat.pet_tick/5; report 1344, designed-values.md). The
  # distance is 40 m. false: a bot walks back as before. COMBAT_PET_CATCH_UP overrides the switch at the start
  # (config/runtime.exs).
  combat_pet_catch_up: true,
  combat_pet_catch_up_distance: 40.0,
  # A ground mount's sprint follows the movement mode as the foot sprint does: always in Sprint mode out of combat, on the
  # key in Run mode, never in Walk mode (BezgelorWorld.Zone.Mobility; designed-values.md, report 1560). false: every
  # mount sprints at once in every mode, as before. MOUNT_SPRINT_FOLLOWS_MODE overrides it at the start (config/runtime.exs).
  mount_sprint_follows_mode: true,
  # Which auras' stacks multiply their property modifiers (BezgelorWorld.Spell.PropertyModifiers; designed-values.md,
  # report 1314): :trailblazing (the Explorer Trailblazing flag buff only), :all (every stacking aura) or :off (a
  # stack counts once, as before). STACK_PROPERTY_MODIFIERS overrides it at the start (config/runtime.exs).
  stack_property_modifiers: :trailblazing,
  # A Creature2 row of the object archetype (29) but the ordinary unit creation type (0), quest-gated, with the
  # object's flags and nothing to use, is a scene prop: not attackable (BezgelorWorld.Zone.SceneProps; designed-values.md,
  # report 1578). false: such rows stay fighting units, as before. SCENE_PROPS_UNIT_OBJECTS overrides it at the start.
  scene_props_unit_objects: true,
  # A SummonVehicle effect (SpellEffectType 0x06) summons its vehicle for a player who casts it, as a
  # SummonMount does (BezgelorWorld.Spell.Caster.summon_vehicle_ok?/1; designed-values.md). false: the
  # effect is ignored, as before. SUMMON_VEHICLE_EFFECT overrides it at the start (config/runtime.exs).
  summon_vehicle_effect: true,
  # The ramps of the hoverboard courses launch a rider who crosses them (BezgelorWorld.Zone.SpeedPads,
  # speed_pads.json kind jump_pad). false: the rider passes through them, as in 1.1.6. JUMP_PADS
  # overrides it at the start (config/runtime.exs).
  jump_pads: true,
  # Outpost M-13's bridge door (reports 1575, 1810): true spawns the door unit on the bridge's map
  # prop, open from the start (BezgelorData.Instances, outpost-m-13.json spawn p0-5). Derived place,
  # designed opening; whether the client draws it open needs a client look, so it is off until then
  # and the test server turns it on. M13_BRIDGE_DOOR overrides it at the start (config/runtime.exs).
  m13_bridge_door: false,
  # The Stalker's Pounce with no foe in reach casts "Pounce - Blink no Target" (Spell4Base 26867: a
  # 25 m leap forward) of the same tier (BezgelorWorld.Spell.DesignedLinks). Designed: no client row
  # casts it; on by default because issue #1001 expects the leap with no enemy target. false keeps
  # the old behaviour (no movement, cooldown spent). POUNCE_WITHOUT_FOE overrides it at the start
  # (config/runtime.exs).
  pounce_without_foe: true,
  # A player's ability that proxies its hit at the unit it took (Esper Crush: the closest foe of the cone,
  # then "the 4 closest foes within 4 m" of it) casts a spell whose AoE target constraints are a circle
  # and that has no telegraph: the circle is round the unit it was cast at (BezgelorWorld.Spell.Caster).
  # Derived from the client's rows; on by default (reports #1007). false restores the old reading, where
  # such a cast hit only its primary target. PROXY_CIRCLE_AT_TARGET overrides it at the start
  # (config/runtime.exs).
  proxy_circle_at_target: true,
  # A Soldier's SWAT tool with no telegraph (the Burrow Buster Grenade, issue 992) hits round the unit it
  # is thrown at, by its AoE target constraints (docs/design/designed-values.md). false: it hits nothing.
  swat_tool_circle: true,
  # The ModifySpellCooldown rows that last (AMPs such as Well Equipped, timed reductions) and only shorten
  # (mode 0 up to x1, mode 2 below 0) stay on their holder and shorten cooldowns as they start, as the client's
  # 0x14046a890 does (designed-values.md, ModifySpellCooldown). false: only running cooldowns change, as
  # before. LASTING_COOLDOWN_MODS overrides it at the start (config/runtime.exs).
  lasting_cooldown_mods: true,
  # A General challenge with a target and a reward pane also counts the uses of the pane's units
  # (Help Wanted 708: its wine glasses and bottles), unless its target is a cast spell (one use, one
  # count). Designed: a pane the target does not name is read as the objects the challenge is about,
  # as Frantic Field Medicine's pane already was. CHALLENGE_PANE_WITH_TARGET overrides it at the start
  # (config/runtime.exs). false restores the target-only reading (BezgelorWorld.Challenge).
  challenge_pane_with_target: true,
  # A challenge that fails with no tier reached (timed out, or left its area before bronze) gets no
  # cooldown, so the failed-challenge panel's Retry button starts it again at once (player report
  # 1078). Designed: the cooldown is NexusForever's "typically 30 minutes" and the retail rule for a
  # failure is not captured. Failures after a tier, and completions, keep the 30-minute cooldown.
  # CHALLENGE_RETRY_WITHOUT_TIER overrides it at the start (config/runtime.exs). false restores the
  # cooldown after every failure (BezgelorWorld.Challenge.fail/4).
  challenge_retry_without_tier: true,
  # A fall that hurts fails Careful Descent (415), the one challenge whose text forbids it
  # ("without taking damage from falling"; GitHub #1709). Designed: the client's tables have no flag
  # for it. CHALLENGE_FALL_DAMAGE_FAILS overrides it at the start (config/runtime.exs); false
  # restores the old behaviour (BezgelorWorld.Challenge.fall_damage/2).
  challenge_fall_damage_fails: true,
  # A trampoline's ForcedMove (kind 11) lifts any player it lands on, as the hoverboard pads'
  # does (BezgelorWorld.Spell.SupportEffects): the Celestion waterspouts, the Grimvault jump pads, the
  # Heat Vent. Off, only the six hoverboard pad spells are listed. Designed; the client's jump is not
  # yet checked. TRAMPOLINE_JUMPS_FOR_ALL overrides it at the start (config/runtime.exs).
  trampoline_jumps_for_all: true,
  # A CCState row aimed at its caster alone lands on a player caster (BezgelorWorld.Spell.AuraEffects): the
  # XAS Retrofitted Cannon's Disable while the player waits in it. Designed; the client's reaction is not
  # yet checked. PLAYER_SELF_CC overrides it at the start (config/runtime.exs). false restores the
  # hostile-target rule.
  player_self_cc: true,
  # A server-started communicator call of the player's zone is also checked when one of the player's
  # quests changes state, not only on zone entry (BezgelorWorld.Zone.PlayerQuests.zone_calls/2): the
  # Caretaker's Automated Repairs call after Seizing Control. Designed. QUEST_CHANGE_CALLS overrides it at
  # the start (config/runtime.exs). false restores zone-entry calls only.
  quest_change_calls: true,
  # Fragment Zero puts the client's exit object (Creature2 69013, "Transport from Fragment Zero", InstancePortal 185)
  # on the surface when the mission's event has ended (BezgelorWorld.Scripts.Shiphand.exit_ship/1); the client has
  # the object but no spawn of it survives, so the place is ours. Designed. FRAGMENT_ZERO_EXIT overrides it at the
  # start (config/runtime.exs). false: no exit ship (`/c leave` still works).
  fragment_zero_exit: true,
  # A player's channeled cast sends no TelegraphPositions in its ServerSpellGo: the client draws
  # the channel's telegraph on the caster itself, and positions left a second, fixed telegraph
  # where the channel began. true: send them, as before (BezgelorWorld.Spell.Caster).
  player_channel_go_telegraphs: false,
  # A player's ServerSpellStart (and ServerSpellConfirmCast) names the caster as primary target
  # only, not as caster: the client pinned a cast's server-placed caster telegraph (the Esper's
  # Telekinetic Strike) where the cast began, beside the one that follows the player. true: name
  # it as caster too, as before (BezgelorWorld.Spell.Caster).
  player_start_caster_position: false,
  # The Dominion units of "An All-Consuming Passion" (8818) at Fezar's marker (designed_spawns.json, switch
  # fezar_units; BezgelorWorld.DesignedSpawns). Off: the Loving Mutation among them is a hostile level 25
  # boss with no visibility gate and would stand 2.5 m from Fezar for everyone; the units placed for the
  # Exile twin stand 90 m away. true: stand them at Fezar. Designed, not checked in a client.
  fezar_units: false

# Loot rates and rules: any key of BezgelorWorld.Loot.Config.defaults/0 (tiers
# merge per tier and key); documented in docs/design/designed-values.md (Loot).
# Realm-wide multipliers are set from the admin portal (/admin/loot) instead.
# config :bezgelor_world, :loot,
#   credits_factor: 1.25,
#   pinata_lifetime_ms: 180_000,
#   tiers: %{standard: %{junk: 0.65, gear: [{5, 0.0005}, {4, 0.006}, {3, 0.04}]}}

# The game event stream (foundation F12, docs/plans/2026-10-11-event-stream.md and
# docs/research/2026-10-11-event-stream.md). Retention: tiers 1 and 2 forever, the
# debug tier 14 days, raw IPs 30 days (the salted hash forever).
config :bezgelor_events,
  sink: Bezgelor.Events.Sink.Postgres,
  buffer: [max_pending: 50_000, batch_size: 500, flush_ms: 1_000],
  rollup_flush_ms: 10_000,
  debug_retention_days: 14,
  debug_default_hours: 24,
  raw_ip_days: 30,
  partition_months_ahead: 2,
  maintenance: true

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
