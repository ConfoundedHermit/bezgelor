defmodule BezgelorWorld.E2E.ClassAbilities16To25Test do
  @moduledoc """
  The survey of the abilities past level 15 (docs/research/*-abilities-16-30.md): a level 25
  Warrior, Engineer, Esper, Medic, Stalker and Spellslinger log in, enter Northern Wilds and
  cast every ability SpellLevel grants them at levels 16-25 (`AbilityPackets.abilities/1`:
  the rows with no prerequisite) at a yeti, with full resources, as
  `class_abilities_test.exs` does for levels 1-6. Each ability should start
  (ServerSpellStart); the outcome of every cast is printed
  (`mix test ... --include sweep --include database`) for the research note.

  A survey, not a gate: the test reports every ability's outcome and asserts only that the
  class cast something, so a gap shows in the report instead of stopping the run. Excluded
  from the default suite with the `:sweep` tag (`test/test_helper.exs`), and by `:database`
  when PostgreSQL is absent.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Realms}
  alias BezgelorProtocol.{AbilityPackets, TcpListener}
  alias BezgelorWorld.{TestClient, TestHelpers}
  alias BezgelorWorld.Zone.Instance

  import BezgelorWorld.AmpWire
  import BezgelorWorld.CombatCase, only: [zone_state: 1]

  @fixation 33_272
  @zone {426, 1}

  @moduletag :sweep
  @moduletag timeout: 1_800_000

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port: parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_class_16_25_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_class_16_25_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_class_16_25_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    email = "e2eclass25#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, account: account, email: email, session_key: session_key, realm: realm}
  end

  defp report(class_name, outcomes) do
    IO.puts("\n#{class_name}:")

    for {base, id, description, outcome, ops, _hits} <- outcomes do
      extra =
        [:server_spell_go, :server_spell_finish, :server_spell_threshold_start, :server_spell_threshold_update,
         :server_spell_threshold_clear, :server_spell_ability_charges, :server_combat_log,
         :server_entity_stat_update_float, :server_player_health_update, :server_entity_command]
        |> Enum.map(fn op -> {op, Enum.count(ops, &(&1 == op))} end)
        |> Enum.reject(&(elem(&1, 1) == 0))
        |> Enum.map_join(" ", fn {op, n} -> "#{op |> Atom.to_string() |> String.replace("server_", "")}x#{n}" end)

      IO.puts("  #{base}/#{id} #{description}: #{inspect(outcome)} #{extra}")
    end
  end

  defp run_class(ctx, class, name) do
    character = create(ctx, class)
    client = log_in(ctx, character)
    {client, _packets} = TestClient.collect(client, 1_500)
    client = TestClient.clear(client)

    target = yeti_in_front(character)
    {outcomes, client} = cast_all(client, character, target)
    TestClient.close(client)
    report(name, outcomes)
    outcomes
  end

  defp prepare_amp_casts(client, character, abilities) do
    case Enum.split_with(abilities, fn {_, spell4, _} -> spell4.id == @fixation end) do
      {[{_, _, index} = fixation], others} ->
        player = EntityId.player(character.id)

        # Check refusal before bringing the yeti into reach. No cooldown is used by a refusal.
        press = cast_packet(100, index, player, true)
        client = TestClient.send_packet(client, :client_cast_spell, press)

        assert {client, {:rejected, [0x97]}} =
                 await_cast(client, 100, @fixation, now_ms() + 30_000)

        target = yeti_in_front(character)
        assert {:ok, :damaged, _} = Instance.damage_creature(@zone, target, player, 1)

        TestHelpers.wait_until(
          fn -> MapSet.member?(zone_state(@zone).players_in_combat, player) end,
          5_000
        )

        # A hit starts combat, but it can time out while the other abilities are surveyed.
        {TestClient.clear(client), target, [fixation | others]}

      {[], _} ->
        {client, yeti_in_front(character), abilities}
    end
  end

  # -- the AMP-gated abilities ------------------------------------------------------------------
  #
  # SpellLevel rows of level 16 gated on an AMP (Prerequisite type 227). A level 25 character
  # with power to spare logs in without the AMPs, commits them over the wire (ClientCommitAmpSpec)
  # and casts what the server added to its spell book then.

  for {class, name} <- [{1, "Warrior"}, {2, "Engineer"}, {3, "Esper"}, {4, "Medic"}, {5, "Stalker"}, {7, "Spellslinger"}] do
    test "#{name} at level 25 casts the AMP-gated abilities once the AMPs are committed", ctx do
      class = unquote(class)
      character = create(ctx, class)
      gated = gated_rows(class)
      assert length(gated) == 3
      amps = amp_list(class, Enum.map(gated, &elem(&1, 1)))
      assert :ok = BezgelorData.Amps.validate(amps, %{class: class, level: 25, bonus_power: 100, unlocked: []})

      # power beyond the level's, so the rings open (the character page's admin does the same)
      state = %{BezgelorDb.ActionSets.new_state() | bonus_power: 100}
      :ok = BezgelorWorld.Ability.Persistence.save(character.id, state)
      on_exit(fn -> BezgelorWorld.Ability.Persistence.reset(character.id) end)

      client = log_in(ctx, character)
      {client, _packets} = TestClient.collect(client, 1_500)
      client = TestClient.clear(client)

      # Not in the spell book at entry
      at_entry = AbilityPackets.abilities(character, [])
      gated_bases = for {spell4, _amp} <- gated, do: AbilityPackets.spell4_base(spell4)
      assert Enum.all?(gated_bases, &(&1 not in at_entry))

      client = TestClient.send_packet(client, :client_commit_amp_spec, commit_packet(amps))
      {client, packets} = TestClient.collect(client, 4_000)
      names = Enum.map(packets, &elem(&1, 0))
      assert :server_amp_list in names
      # one ability item and spell update per gated ability, from the next Ability slot on
      assert Enum.count(names, &(&1 == :server_item_add)) == 3
      assert Enum.count(names, &(&1 == :server_spell_update)) == 3
      client = TestClient.clear(client)

      grown = AbilityPackets.abilities(character, amps)
      added = grown -- at_entry
      assert Enum.sort(added) == Enum.sort(gated_bases)

      abilities =
        for {spell4_id, _amp} <- gated do
          {:ok, spell4} = Store.get(:spells, spell4_id)
          # the session's list is the entry list with the new ones appended, in grant order
          index = length(at_entry) + Enum.find_index(added, &(&1 == spell4.base_spell_id))
          {spell4.base_spell_id, spell4, index}
        end

      {client, target, abilities} = prepare_amp_casts(client, character, abilities)
      {outcomes, client} = cast_all(client, character, target, abilities)
      TestClient.close(client)
      report(unquote(name) <> " (AMP-gated)", outcomes)

      assert length(outcomes) == 3
      assert Enum.all?(outcomes, &(elem(&1, 3) == :started)), inspect(outcomes)
    end
  end

  for {class, name} <- [{1, "Warrior"}, {2, "Engineer"}, {3, "Esper"}, {4, "Medic"}, {5, "Stalker"}, {7, "Spellslinger"}] do
    test "#{name} at level 25", ctx do
      outcomes = run_class(ctx, unquote(class), unquote(name))
      assert outcomes != []
      started = Enum.count(outcomes, &(elem(&1, 3) == :started))
      IO.puts("#{unquote(name)}: #{started} of #{length(outcomes)} started")
    end
  end
end
