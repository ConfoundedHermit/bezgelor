defmodule BezgelorDb.ActionSetsTest do
  use ExUnit.Case

  alias BezgelorDb.{Accounts, ActionSets, Characters, Repo}

  @moduletag :database

  setup do
    case Repo.start_link([]) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end

    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    {:ok, account} = Accounts.create_account("sets#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(BezgelorDb.Realms.list_realms()) ||
        elem(
          BezgelorDb.Realms.create_realm(%{name: "Sets", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Sets#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    {:ok, character: character}
  end

  test "a character with nothing saved has the default state", %{character: c} do
    assert ActionSets.load(c.id) == ActionSets.new_state()
  end

  test "sets, tiers, AMPs, shortcuts and progression round-trip", %{character: c} do
    state = %{
      ActionSets.new_state()
      | active: 1,
        innate: 1,
        unlocked_specs: [0, 1, 3],
        unlocked_amps: [20, 30],
        bonus_power: 2,
        bonus_tier_points: 1,
        last_switch_at: ~U[2026-10-11 12:00:00.000000Z],
        sets: %{
          0 => %{
            slots: %{0 => 18309, 3 => 38711},
            tiers: %{18309 => 5},
            amps: [23, 24],
            shortcuts: %{12 => {3, 26}, 30 => {1, 1234}}
          },
          2 => %{ActionSets.empty_set() | slots: %{1 => 7}}
        }
    }

    assert :ok = ActionSets.save(c.id, state)
    assert ActionSets.load(c.id) == state
  end

  test "saving again replaces a set (idempotent)", %{character: c} do
    one = %{ActionSets.new_state() | sets: %{0 => %{ActionSets.empty_set() | slots: %{0 => 1, 1 => 2}}}}
    two = %{ActionSets.new_state() | sets: %{0 => %{ActionSets.empty_set() | slots: %{4 => 3}, amps: [23]}}}

    assert :ok = ActionSets.save(c.id, one)
    assert :ok = ActionSets.save(c.id, one)
    assert :ok = ActionSets.save(c.id, two)

    assert ActionSets.load(c.id).sets == two.sets
  end

  test "preferred tiers round-trip, survive unrelated edits and clear on replacement", %{character: c} do
    bar = %{ActionSets.empty_set() | slots: %{0 => 18309, 1 => 37968}, tiers: %{18309 => 3, 37968 => 2}}
    preferred = %{18309 => 2}
    first = Map.put(bar, :preferred_tiers, preferred)
    saved = %{ActionSets.new_state() | sets: %{0 => first, 1 => bar}}

    assert :ok = ActionSets.save(c.id, saved)
    assert ActionSets.load(c.id) == saved

    shortcuts = %{12 => {3, 26}}
    other_preference = %{37968 => 2}

    assert {:ok, nil} =
             ActionSets.edit(
               c.id,
               fn _ -> %{sets: %{0 => %{shortcuts: shortcuts}, 1 => %{preferred_tiers: other_preference}}} end,
               0
             )

    edited = %{
      saved
      | sets: %{0 => %{first | shortcuts: shortcuts}, 1 => Map.put(bar, :preferred_tiers, other_preference)}
    }
    assert ActionSets.load(c.id) == edited

    replacement = %{bar | shortcuts: shortcuts}
    assert :ok = ActionSets.save(c.id, %{edited | sets: %{0 => replacement}})
    assert ActionSets.load(c.id) == put_in(edited, [:sets, 0], replacement)

    assert {:ok, nil} = ActionSets.edit(c.id, fn _ -> %{sets: %{1 => %{preferred_tiers: %{}}}} end, 0)
    assert ActionSets.load(c.id) == %{saved | sets: %{0 => replacement, 1 => bar}}
  end

  test "saving an empty first set is distinct from removing saved sets", %{character: c} do
    empty = ActionSets.empty_set()
    saved = %{ActionSets.new_state() | bonus_power: 2, unlocked_amps: [20], sets: %{0 => empty}}

    assert :ok = ActionSets.save(c.id, saved)
    assert :ok = ActionSets.save(c.id, %{saved | sets: %{}})
    assert ActionSets.load(c.id) == saved

    assert :ok = ActionSets.reset_sets(c.id)
    assert :ok = ActionSets.reset_sets(c.id)
    assert ActionSets.load(c.id) == %{saved | sets: %{}}
  end

  test "action set 0 is always unlocked in the mask" do
    assert ActionSets.mask_from_specs([1, 2]) == 7
    assert ActionSets.specs_from_mask(6) == [0, 1, 2]
    assert ActionSets.specs_from_mask(0) == [0]
  end
end
