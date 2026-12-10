defmodule BezgelorPortalWeb.Admin.CharacterAbilitiesLiveTest do
  @moduledoc """
  The abilities tab of the character page: a character's action sets, tiers,
  AMPs and stance, the resets and grants an admin can make (audit logged), an
  online character told at once, and the player's own read-only view.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false

  @moduletag permissions: [
               "characters.view",
               "characters.modify_abilities",
               "characters.modify_level"
             ]

  alias BezgelorCore.Entity
  alias BezgelorData.{Abilities, Amps}
  alias BezgelorDb.{Accounts, ActionSets, Authorization, Characters, Paths}
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world_id 59_997
  @guid 0x2000_7101
  # Warrior: Relentless Strikes (9 tiers); Critical Hit I and II (AMPs 23, 24)
  @relentless 18309

  setup do
    {:ok, account} = Accounts.create_account("abil#{System.unique_integer([:positive])}@test.local", "password")

    realm =
      List.first(BezgelorDb.Realms.list_realms()) ||
        elem(BezgelorDb.Realms.create_realm(%{name: "AbilRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Tiers#{rem(System.unique_integer([:positive]), 100_000)}",
        sex: 0,
        race: 1,
        class: 1,
        level: 15,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    state = %{
      ActionSets.new_state()
      | innate: 1,
        sets: %{
          0 => %{ActionSets.empty_set() | slots: %{0 => @relentless}, tiers: %{@relentless => 3}, amps: [23, 24]}
        }
    }

    :ok = ActionSets.save(character.id, state)
    {:ok, character: character, account: account}
  end

  test "shows the sets with names, tiers, AMPs and the points left", %{conn: conn, character: character} do
    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    html = view |> element("button[phx-value-tab='abilities']") |> render_click()

    assert html =~ "Relentless Strikes"
    assert html =~ "3 / 9"
    assert html =~ "Critical Hit"
    assert html =~ "Offline"
    # level 15: 6 tier points, 2 spent; 12 AMP power, 2 spent
    assert view |> element("#tier-points") |> render() =~ "4 / 6"
    assert view |> element("#amp-power") |> render() =~ "10 / 12"
    assert view |> element("#stance") |> render() =~ "2 of 2"
    assert html =~ "Action set 4"
  end

  test "Reset AMPs and Reset tiers edit the stored state of an offline character and are audit logged",
       %{conn: conn, character: character, admin: admin} do
    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-value-tab='abilities']") |> render_click()

    html = view |> element("button", "Reset AMPs") |> render_click()
    assert html =~ "Reset amps"
    state = ActionSets.load(character.id)
    assert state.sets[0].amps == []
    assert state.sets[0].tiers == %{@relentless => 3}

    html = view |> element("button", "Reset tiers") |> render_click()
    assert html =~ "Reset tiers"
    assert ActionSets.load(character.id).sets[0].tiers == %{}

    actions = Enum.map(Authorization.get_account_audit_history(admin), & &1.action)
    assert "character.ability_reset" in actions
  end

  test "Reset action sets removes the saved bars and restores only the starter bar on reload",
       %{conn: conn, character: character} do
    original = ActionSets.load(character.id)
    saved = %{original.sets[0] | shortcuts: %{12 => {3, 26}}}

    original = %{
      original
      | active: 1,
        unlocked_specs: [0, 2],
        unlocked_amps: [20],
        bonus_power: 3,
        bonus_tier_points: 2,
        last_switch_at: ~U[2026-10-11 12:00:00.000000Z],
        sets: %{0 => saved, 1 => saved}
    }

    assert :ok = ActionSets.save(character.id, original)
    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-value-tab='abilities']") |> render_click()

    assert view |> element("button", "Reset action sets") |> render_click() =~ "Reset sets"
    assert ActionSets.load(character.id) == %{original | sets: %{}}

    restored = AbilityPackets.spec_state(Characters.get_character(character.id))
    starter = %{0 => @relentless, 1 => 37968, 2 => 38017}
    assert restored.sets[0] == %{ActionSets.empty_set() | slots: starter}
    assert restored.sets[1] == ActionSets.empty_set()
  end

  test "offline bonus and unlock edits preserve a nonzero Path spell and leave unsaved sets absent",
       %{conn: conn, character: character} do
    # Settler's Campfire, earned at Settler level 4 (270 Path XP).
    campfire = 18975
    assert :ok = Paths.set_active_path(character.id, 1)

    earned = %{path: 1, unlocked: true, total_xp: 270, level_rewarded: 4}
    assert :ok = Paths.save_entry(character.id, earned)

    bar = %{ActionSets.empty_set() | slots: %{3 => campfire}}
    sets = %{0 => ActionSets.empty_set(), 1 => bar}
    assert :ok = ActionSets.save(character.id, %{ActionSets.new_state() | sets: sets})

    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-value-tab='abilities']") |> render_click()

    view |> form("#bonus-form", %{"power" => "3", "points" => "2"}) |> render_submit()
    state = ActionSets.load(character.id)
    assert {state.bonus_power, state.bonus_tier_points} == {3, 2}
    assert state.sets == sets

    view |> element("#set-2 button", "Unlock") |> render_click()
    state = ActionSets.load(character.id)
    assert 2 in state.unlocked_specs
    assert state.sets == sets

    restored = AbilityPackets.spec_state(Characters.get_character(character.id))
    assert restored.sets[0] == ActionSets.empty_set()
    assert restored.sets[1].slots == %{3 => campfire}
  end

  test "offline bonus reductions account for tier points spent in an inactive set",
       %{conn: conn, character: character} do
    # At level 10, there is one native point. Each of these tier-2 abilities costs one.
    spent = %{
      ActionSets.empty_set()
      | slots: %{0 => @relentless, 1 => 37968},
        tiers: %{@relentless => 2, 37968 => 2}
    }

    sets = %{0 => ActionSets.empty_set(), 1 => spent}
    original = %{ActionSets.new_state() | bonus_tier_points: 2, sets: sets}
    assert :ok = ActionSets.save(character.id, original)

    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-click='show_level_modal']") |> render_click()

    assert view |> form("#level-modal form[phx-submit='set_level']", %{"level" => "10"}) |> render_submit() =~
             "Level set to 10"

    assert view |> element("button[phx-value-tab='abilities']") |> render_click() =~ "Offline"

    assert view |> form("#bonus-form", %{"power" => "0", "points" => "0"}) |> render_submit() =~
             "Refused: :ability_budget_exceeded"

    assert ActionSets.load(character.id) == original

    assert view |> form("#bonus-form", %{"power" => "0", "points" => "1"}) |> render_submit() =~
             "Bonus tier points 1 set"

    assert ActionSets.load(character.id) == %{original | bonus_tier_points: 1}

    assert %{sets: %{1 => %{tiers: tiers}}} =
             AbilityPackets.spec_state(Characters.get_character(character.id))

    assert tiers == spent.tiers
  end

  test "action sets can be unlocked, locked and given bonus power and points", %{conn: conn, character: character} do
    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-value-tab='abilities']") |> render_click()

    view |> element("#set-2 button", "Unlock") |> render_click()
    assert 2 in ActionSets.load(character.id).unlocked_specs

    view |> element("#set-2 button", "Lock") |> render_click()
    refute 2 in ActionSets.load(character.id).unlocked_specs

    html = view |> form("#bonus-form", %{"power" => "3", "points" => "2"}) |> render_submit()
    assert html =~ "Bonus AMP power 3"
    state = ActionSets.load(character.id)
    assert {state.bonus_power, state.bonus_tier_points} == {3, 2}
    assert view |> element("#amp-power") |> render() =~ "/ 15"

    html = view |> form("#unlock-amp-form", %{"amp_id" => "20"}) |> render_submit()
    assert html =~ "AMP 20 unlocked"
    assert ActionSets.load(character.id).unlocked_amps == [20]

    html = view |> form("#unlock-amp-form", %{"amp_id" => "999999"}) |> render_submit()
    assert html =~ "No such AMP"
  end

  test "stale bonus forms preserve independent AMP and tier changes", %{
    conn: conn,
    character: character,
    admin: admin
  } do
    {:ok, power_view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    {:ok, tier_view, _} = live(conn, ~p"/admin/characters/#{character.id}")

    for view <- [power_view, tier_view] do
      view |> element("button[phx-value-tab='abilities']") |> render_click()
      assert has_element?(view, "#bonus-form input[name='power'][value='0']")
      assert has_element?(view, "#bonus-form input[name='points'][value='0']")
    end

    power_view |> form("#bonus-form", %{"power" => "3", "points" => "0"}) |> render_submit()
    assert %{bonus_power: 3, bonus_tier_points: 0} = ActionSets.load(character.id)

    tier_view |> form("#bonus-form", %{"power" => "0", "points" => "2"}) |> render_submit()
    assert %{bonus_power: 3, bonus_tier_points: 2} = ActionSets.load(character.id)

    assert power_view
           |> form("#bonus-form", %{"power" => "3", "points" => "0"})
           |> render_submit() =~
             "No bonus changes submitted."

    assert %{bonus_power: 3, bonus_tier_points: 2} = ActionSets.load(character.id)

    assert [%{details: first}, %{details: second}] =
             Authorization.list_audit_log(admin_id: admin.id, action: "character.ability_bonus")

    assert %{"tier_points" => 2, "online" => false} in [first, second]
    assert %{"power" => 3, "online" => false} in [first, second]
  end

  @tag permissions: ["characters.view"]
  test "without the permission the tab is read only", %{conn: conn, character: character} do
    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    html = view |> element("button[phx-value-tab='abilities']") |> render_click()
    assert html =~ "Read only"
    refute html =~ "Reset AMPs"
    refute has_element?(view, "#ability-actions")
  end

  test "an online character is changed through its zone, told at once, and audit logged",
       %{conn: conn, character: character, admin: admin} do
    start_online(character)

    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    html = view |> element("button[phx-value-tab='abilities']") |> render_click()
    assert html =~ "Online"

    assert view |> element("button", "Reset AMPs") |> render_click() =~ "Reset amps"
    assert ActionSets.load(character.id).sets[0].amps == []
    assert_receive {:sent, :server_amp_list}, 2_000
    assert_receive {:sent, :server_ability_points}, 2_000

    assert [%{target_type: "character", target_id: target_id, details: %{"online" => true}}] =
             Authorization.list_audit_log(admin_id: admin.id, action: "character.ability_reset")

    assert target_id == character.id
  end

  test "an online level decrease constrains bonus reductions before the player relogs",
       %{conn: conn, character: character} do
    assert {:ok, character} = Characters.admin_set_level(character, 17)
    # The 13-power build from the loadout tests, plus AMP 53 (the next in AMP 52's series).
    amps = [23, 24, 25, 27, 28, 29, 35, 36, 37, 16, 17, 18, 52, 53]
    assert :ok = Amps.validate(amps, %{class: 1, level: 16, bonus_power: 1, unlocked: []})
    assert Amps.power_used(amps) == 14
    assert Abilities.amp_power(16) == 13
    assert Abilities.amp_power(17) == 14
    set = %{ActionSets.empty_set() | amps: amps}
    original = %{ActionSets.new_state() | sets: %{0 => set}, bonus_power: 1, bonus_tier_points: 1}
    assert :ok = ActionSets.save(character.id, original)
    {entity, conn_pid} = start_online(character)

    {:ok, view, _} = live(conn, ~p"/admin/characters/#{character.id}")
    view |> element("button[phx-click='show_level_modal']") |> render_click()

    assert view |> form("#level-modal form[phx-submit='set_level']", %{"level" => "16"}) |> render_submit() =~
             "Level set to 16"

    assert %{level: 16} = lowered = Characters.get_character(character.id)
    assert {:ok, %{level: 17}} = Instance.get_entity({@world_id, 1}, @guid)

    assert view |> element("button[phx-value-tab='abilities']") |> render_click() =~ "Online"

    reduce_power = fn ->
      view |> form("#bonus-form", %{"power" => "0", "points" => "1"}) |> render_submit()
    end

    assert reduce_power.() =~ "Refused: :ability_budget_exceeded"
    assert ActionSets.load(character.id) == original
    refute_receive {:sent, :server_amp_power_update}

    assert :ok = Instance.spec_request({@world_id, 1}, @guid, {:set_spec, 1})
    assert_receive {:sent, :server_spec_changed}, 2_000
    assert %{active: 1} = ActionSets.load(character.id)
    assert reduce_power.() =~ "Refused: :ability_budget_exceeded"

    assert view |> form("#bonus-form", %{"power" => "1", "points" => "0"}) |> render_submit() =~
             "Bonus tier points 0 set"

    assert {:ok, _} = Instance.leave({@world_id, 1}, @guid)
    assert :ok = Instance.enter({@world_id, 1}, %{entity | level: 16}, lowered, conn_pid)
    saved = ActionSets.load(character.id)
    assert {saved.active, saved.bonus_power, saved.bonus_tier_points} == {1, 1, 0}
    assert %{active: 1, sets: %{0 => %{amps: ^amps}}} = AbilityPackets.spec_state(lowered)
  end

  defp start_online(character) do
    {:ok, _pid} = InstanceSupervisor.start_instance(@world_id, 1, %{id: @world_id, name: "Ability Test Zone"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@world_id, 1) end)

    entity = %Entity{
      guid: @guid,
      type: :player,
      name: character.name,
      level: character.level,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    # The fake connection reports the packets the zone sends the client.
    test = self()

    conn_pid =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    :ok =
      Instance.enter(
        {@world_id, 1},
        entity,
        character,
        conn_pid
      )

    :ok = WorldManager.register_session(character.account_id, character.id, character.name, self())
    :ok = WorldManager.set_entity_guid(character.account_id, @guid)
    :ok = WorldManager.update_session_zone(character.account_id, @world_id, 1)
    on_exit(fn -> WorldManager.unregister_session(character.account_id) end)

    {entity, conn_pid}
  end

  test "a player sees their own character's sets read-only", %{conn: conn, admin: admin} do
    {:ok, mine} =
      Characters.create_character(admin.id, %{
        realm_id: List.first(BezgelorDb.Realms.list_realms()).id,
        name: "Mine#{rem(System.unique_integer([:positive]), 100_000)}",
        sex: 0,
        race: 1,
        class: 1,
        level: 15,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    :ok = ActionSets.save(mine.id, %{ActionSets.new_state() | sets: %{0 => %{ActionSets.empty_set() | amps: [23]}}})

    {:ok, view, _} = live(conn, ~p"/characters/#{mine.id}")
    html = view |> element("button", "Abilities") |> render_click()
    assert html =~ "Critical Hit"
    refute html =~ "Reset AMPs"
    refute html =~ "reach the client now"
  end
end
