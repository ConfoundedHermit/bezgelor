defmodule BezgelorWorld.Combat.CombatStatePropertiesTest do
  @moduledoc """
  Property-based tests of the pure combat state the zone keeps: auras and
  their stacking (`Spell.Auras`), interrupt armor (`Spell.InterruptArmor`),
  shields and absorbs (`Zone.PlayerResources`) and threat (`BezgelorCore.AI`).
  Random sequences of operations must keep every invariant.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, InterruptArmor}
  alias BezgelorWorld.Zone.PlayerResources

  # Real spells with each kind of stacking rule: ungrouped, grouped per caster,
  # grouped across casters, with caps above one.
  setup_all do
    rows = Store.list(:spell4_auras)

    pick = fn pred ->
      rows
      |> Enum.filter(fn row ->
        id = Map.get(row, :id)
        is_integer(id) and pred.(Auras.rule(id))
      end)
      |> Enum.take(3)
      |> Enum.map(& &1.id)
    end

    spells =
      Enum.uniq(
        pick.(&(not &1.grouped)) ++
          pick.(&(&1.grouped and not &1.shared and &1.cap > 1)) ++
          pick.(&(&1.grouped and &1.shared and &1.cap > 1)) ++
          pick.(&(&1.grouped and &1.cap <= 1))
      )

    assert length(spells) >= 4, "too few spells with stacking rules in Spell4Aura"
    {:ok, spells: spells}
  end

  # -- auras ------------------------------------------------------------------------

  defp aura_ops(spells) do
    op =
      StreamData.one_of([
        StreamData.tuple(
          {StreamData.constant(:add), StreamData.member_of(spells), StreamData.integer(1..3),
           StreamData.integer(1..4), StreamData.member_of([0, 500, 2_000, 10_000])}
        ),
        StreamData.tuple({StreamData.constant(:wait), StreamData.integer(0..3_000)}),
        StreamData.tuple({StreamData.constant(:expire)}),
        StreamData.tuple({StreamData.constant(:remove_caster), StreamData.integer(1..3)})
      ])

    StreamData.list_of(op, max_length: 40)
  end

  defp run_aura_ops(ops) do
    Enum.reduce(ops, {%{}, 0, 1, []}, fn
      {:add, spell, caster, cast, duration}, {auras, now, uid, events} ->
        aura = %{
          effect_unique_id: uid,
          effect_id: 1,
          spell4_id: spell,
          caster_guid: caster,
          cast_id: cast,
          duration: duration,
          type: 0
        }

        {auras, ev} = Auras.add(auras, aura, now)
        {auras, now, uid + 1, events ++ ev}

      {:wait, ms}, {auras, now, uid, events} ->
        {auras, now + ms, uid, events}

      {:expire}, {auras, now, uid, events} ->
        {auras, ev} = Auras.expire(auras, now)
        refute Enum.any?(Map.values(auras), &Auras.expired?(&1, now))
        {auras, now, uid, events ++ ev}

      {:remove_caster, caster}, {auras, now, uid, events} ->
        {auras, ev} = Auras.remove(auras, &(&1.caster_guid == caster), :removed)
        refute Enum.any?(Map.values(auras), &(&1.caster_guid == caster))
        {auras, now, uid, events ++ ev}
    end)
  end

  property "auras: keys match ids, stacks stay within the cap, groups within their cap", %{spells: spells} do
    check all(ops <- aura_ops(spells), max_runs: 300) do
      {auras, now, _uid, events} = run_aura_ops(ops)

      for {key, aura} <- auras do
        assert key == aura.effect_unique_id
        rule = Auras.rule(aura.spell4_id)
        assert aura.stacks >= 1 and aura.stacks <= max(rule.cap, 1)
        # A timed aura expires when its duration says.
        if aura.duration > 0, do: assert(aura.expires_at == aura.applied_at + aura.duration)
        if aura.duration == 0, do: assert(is_nil(aura.expires_at))
      end

      # Grouped spells: never more applications in a group's scope than its cap.
      for aura <- Map.values(auras), rule = Auras.rule(aura.spell4_id), rule.grouped do
        in_scope =
          auras
          |> Map.values()
          |> Enum.filter(fn a ->
            Auras.rule(a.spell4_id).group == rule.group and (rule.shared or a.caster_guid == aura.caster_guid)
          end)
          |> Enum.uniq_by(&{&1.cast_key, &1.spell4_id})

        assert length(in_scope) <= max(rule.cap, 1),
               "group #{rule.group} (cap #{rule.cap}) holds #{length(in_scope)} applications"
      end

      # Every aura held was announced, and nothing removed is still held.
      added = for {:added, a} <- events, into: MapSet.new(), do: a.effect_unique_id
      assert MapSet.subset?(MapSet.new(Map.keys(auras)), added)

      for {:removed, a, _reason} <- events,
          not Enum.any?(events, &match?({:added, %{effect_unique_id: id}} when id == a.effect_unique_id, &1)) do
        refute Map.has_key?(auras, a.effect_unique_id)
      end

      # Expiring at a much later time leaves only the lasting ones.
      {left, _} = Auras.expire(auras, now + 1_000_000)
      assert Enum.all?(Map.values(left), &is_nil(&1.expires_at))
    end
  end

  # -- interrupt armor --------------------------------------------------------------

  property "interrupt armor: each interrupting CC takes one point, and only an unarmored target is CC'd" do
    check all(
            base <- StreamData.integer(0..5),
            aura_points <- StreamData.list_of(StreamData.integer(0..3), max_length: 3),
            hits <- StreamData.integer(0..12)
          ) do
      auras =
        aura_points
        |> Enum.with_index(1)
        |> Map.new(fn {points, i} -> {i, %{effect_unique_id: i, interrupt_armor: points, applied_at: i}} end)

      total = base + Enum.sum(aura_points)

      {outcomes, final_base, final_auras} =
        Enum.reduce(1..max(hits, 1)//1, {[], base, auras}, fn _, {out, b, a} ->
          {outcome, b, a} = InterruptArmor.hit(b, a)
          {out ++ [outcome], b, a}
        end)

      outcomes = Enum.take(outcomes, max(hits, 1))
      blocked = Enum.count(outcomes, &(&1 == :blocked))

      # Exactly as many blocks as points; every CC after them applies.
      assert blocked == min(total, length(outcomes))
      assert Enum.take(outcomes, blocked) |> Enum.all?(&(&1 == :blocked))
      assert Enum.drop(outcomes, blocked) |> Enum.all?(&(&1 == :applies))
      assert final_base >= 0
      assert Enum.all?(Map.values(final_auras), &(&1.interrupt_armor >= 0))
      # Aura armor goes first.
      if blocked <= Enum.sum(aura_points), do: assert(final_base == base)
    end
  end

  property "only the crowd-control states that interrupt use armor" do
    check all(cc <- StreamData.integer(0..40)) do
      assert InterruptArmor.interrupt?(cc) == (cc in InterruptArmor.interrupts())
      # Root 2, Snare 10, Taunt 13 never use armor.
      if cc in [2, 10, 13], do: refute(InterruptArmor.interrupt?(cc))
    end
  end

  # -- shields and absorbs ------------------------------------------------------------

  defp shield_info(max, props) do
    %{properties: Map.merge(%{41 => max / 1}, props), shield: nil, shield_hit_at: nil}
  end

  property "shields stay between 0 and their maximum and refill only after the reboot time" do
    check all(
            max <- StreamData.integer(0..50_000),
            regen <- StreamData.float(min: 0.0, max: 1.0),
            reboot <- StreamData.integer(0..10_000),
            ops <-
              StreamData.list_of(
                StreamData.one_of([
                  StreamData.tuple({StreamData.constant(:hit), StreamData.integer(0..60_000)}),
                  StreamData.tuple({StreamData.constant(:heal), StreamData.integer(0..60_000)}),
                  StreamData.tuple({StreamData.constant(:tick), StreamData.integer(1..1_000)})
                ]),
                max_length: 40
              )
          ) do
      info = shield_info(max, %{176 => regen, 178 => reboot / 1, 177 => 500.0})

      Enum.reduce(ops, {info, 0}, fn
        {:hit, amount}, {info, now} ->
          before = PlayerResources.shield(info)
          {info, _} = PlayerResources.consume_shield(info, 1, amount, now)
          assert PlayerResources.shield(info) == max(before - amount, 0)
          {info, now}

        {:heal, amount}, {info, now} ->
          before = PlayerResources.shield(info)
          {info, _} = PlayerResources.heal_shield(info, 1, amount)
          assert PlayerResources.shield(info) == min(before + amount, max)
          {info, now}

        {:tick, ms}, {info, now} ->
          now = now + ms
          before = PlayerResources.shield(info)
          {info, _} = PlayerResources.regen_shield(info, 1, now, ms)
          after_ = PlayerResources.shield(info)
          assert after_ >= before and after_ <= max

          if after_ > before do
            hit_at = info.shield_hit_at
            assert is_nil(hit_at) or now - hit_at >= reboot
          end

          {info, now}
      end)
    end
  end

  property "absorbs: the largest grant wins, only one pool pays per hit, and expiry ends grants" do
    check all(
            grants <- StreamData.list_of(StreamData.tuple({StreamData.integer(1..5_000), StreamData.member_of([0, 1_000, 5_000])}), max_length: 6),
            hits <- StreamData.list_of(StreamData.integer(0..3_000), max_length: 6)
          ) do
      info =
        grants
        |> Enum.with_index(1)
        |> Enum.reduce(%{}, fn {{amount, duration}, id}, info ->
          before = PlayerResources.absorb_left(info, 0)
          existing = PlayerResources.active_absorb(info, 0)

          aura = %{
            absorb: amount,
            expires_at: if(duration > 0, do: duration),
            effect_unique_id: id
          }

          granted = PlayerResources.add_absorb(info, aura, 0)
          assert PlayerResources.absorb_left(granted, 0) == max(before, amount)
          assert PlayerResources.active_absorb(granted, 0).effect_unique_id ==
                   if(amount > before, do: id, else: existing.effect_unique_id)

          granted
        end)

      Enum.reduce(hits, info, fn hit, before ->
        after_hit = PlayerResources.consume_absorb(before, hit, 1)

        case PlayerResources.active_absorb(before, 1) do
          %{amount: left, effect_unique_id: id} when left > hit ->
            assert %{effect_unique_id: ^id, amount: amount} =
                     PlayerResources.active_absorb(after_hit, 1)

            assert amount == left - hit
            assert Map.delete(after_hit.absorbs, id) == Map.delete(before.absorbs, id)

          %{effect_unique_id: id} ->
            assert after_hit.absorbs == Map.delete(before.absorbs, id)

            largest =
              after_hit.absorbs |> Map.values() |> Enum.map(& &1.amount) |> Enum.max(fn -> 0 end)

            assert PlayerResources.absorb_left(after_hit, 1) == largest

          nil ->
            assert PlayerResources.absorb_left(after_hit, 1) == 0
        end

        after_hit
      end)
      |> then(fn info ->
        # Timed grants are gone after they expire.
        if Enum.all?(grants, fn {_, d} -> d > 0 end),
          do: assert(PlayerResources.absorb_left(info, 10_000) == 0)
      end)
    end
  end

  # -- threat -----------------------------------------------------------------------

  property "threat: the target is the top of the list, and removing a unit never leaves it there" do
    check all(
            adds <- StreamData.list_of(StreamData.tuple({StreamData.integer(1..6), StreamData.integer(0..10_000)}), min_length: 1, max_length: 30),
            removed <- StreamData.integer(1..6)
          ) do
      ai = Enum.reduce(adds, AI.new({0.0, 0.0, 0.0}), fn {guid, amount}, ai -> AI.add_threat(ai, guid, amount) end)

      totals = Enum.reduce(adds, %{}, fn {g, a}, acc -> Map.update(acc, g, a, &(&1 + a)) end)
      assert ai.threat_table == totals

      top = AI.highest_threat_target(ai)
      assert totals[top] == Enum.max(Map.values(totals))
      assert MapSet.new(AI.get_combat_participants(ai)) == MapSet.new(Map.keys(totals))

      ai = AI.remove_threat_target(ai, removed)
      refute Map.has_key?(ai.threat_table, removed)
      if ai.threat_table != %{}, do: refute(AI.highest_threat_target(ai) == removed)
    end
  end

  # -- diminishing returns ------------------------------------------------------------

  property "taunt and pacify: at most 3 in any rolling 10 s, each 25% shorter; other CC undiminished" do
    check all(
            gaps <- StreamData.list_of(StreamData.integer(0..6_000), min_length: 1, max_length: 30),
            cc <- StreamData.member_of([13, 14, 0, 8, 2])
          ) do
      {accepted, _history, _now} =
        Enum.reduce(gaps, {[], %{}, 0}, fn gap, {acc, history, now} ->
          now = now + gap

          case BezgelorWorld.Spell.DiminishingReturns.apply(history, cc, now) do
            {:ok, factor, history} -> {[{now, factor} | acc], history, now}
            {:immune, history} -> {acc, history, now}
          end
        end)

      accepted = Enum.reverse(accepted)

      if cc in [13, 14] do
        for {t, factor} <- accepted do
          earlier = Enum.count(accepted, fn {u, _} -> u < t and t - u < 10_000 end)
          same_time = Enum.count(accepted, fn {u, _} -> u == t end)
          assert earlier + same_time <= 3
          assert factor in [1.0, 0.75, 0.5]
        end
      else
        assert length(accepted) == length(gaps)
        assert Enum.all?(accepted, fn {_, f} -> f == 1.0 end)
      end
    end
  end
end
