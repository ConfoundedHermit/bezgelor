defmodule BezgelorWorld.Spell.Charges do
  @moduledoc """
  Ability charges (Spell4 abilityChargeCount / abilityRechargeTime /
  abilityRechargeCount), ported from NexusForever `CharacterSpell`: an ability
  with charges starts full; each cast uses one (`Spell.CheckCast` fails with
  SpellNoCharges at 0); while below the maximum, every abilityRechargeTime it
  regains abilityRechargeCount. Each change is sent as
  ServerSpellAbilityCharges (Spell4Base id, count). Concentrated Blade (Esper,
  level 4) and Punish (Stalker, level 5) have two.

  A pool belongs to the same Spell4Base the client sees. Store charges spent,
  not charges left, so changing the cap does not undo a spend. The held rank
  sets the cap and recharge amount. Keep the last charged rank for recharging
  while an uncharged rank is held, and keep the due time across map changes.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellAbilityCharges

  @doc "The ability's maximum charges (0: it has none)."
  @spec max(map()) :: non_neg_integer()
  def max(spell4), do: Map.get(spell4, :ability_charge_count, 0) || 0

  @doc "Charges left (the maximum when unused)."
  @spec count(map(), map()) :: non_neg_integer()
  def count(charges, spell4) do
    case Map.get(charges, spell4.base_spell_id) do
      %{spent: spent} -> Kernel.max(max(spell4) - spent, 0)
      nil -> max(spell4)
    end
  end

  @doc "Can the ability be cast (no charges, or one left)?"
  @spec available?(map(), map()) :: boolean()
  def available?(charges, spell4), do: max(spell4) == 0 or count(charges, spell4) > 0

  @doc "Use a charge: the new state and the actions (the charge packet, and the recharge timer if it wasn't running)."
  @spec use(map(), map(), integer()) :: {map(), list()}
  def use(charges, spell4, now) do
    if max(spell4) == 0 do
      {charges, []}
    else
      base = spell4.base_spell_id
      entry = Map.get(charges, base, %{spent: 0, due_at: nil})
      due_at = entry.due_at || now + recharge_time(spell4)
      timer = if entry.due_at, do: [], else: [schedule(base, due_at, now)]

      charges =
        Map.put(charges, base, %{spent: entry.spent + 1, spell4_id: spell4.id, due_at: due_at})

      {charges, [packet(spell4, count(charges, spell4)) | timer]}
    end
  end

  @doc "A recharge timer fired: regain charges and start the next interval if needed."
  @spec recharge(map(), map(), integer(), boolean()) :: {map(), list()}
  def recharge(charges, spell4, now, publish?) do
    base = spell4.base_spell_id

    case Map.get(charges, base) do
      # A full grant can leave an older callback queued for this base.
      %{spent: spent, due_at: due_at} when due_at <= now ->
        spent = Kernel.max(spent - recharge_count(spell4), 0)
        due_at = now + recharge_time(spell4)
        {charges, timer} = refill(charges, spell4, spent, due_at, now)
        actions = if publish?, do: [packet(spell4, count(charges, spell4)) | timer], else: timer
        {charges, actions}

      _ ->
        {charges, []}
    end
  end

  @doc "Apply recharges due in transit, then schedule the next one in the destination."
  @spec resume(map(), map(), integer()) :: {map(), list()}
  def resume(charges, spell4, now) do
    base = spell4.base_spell_id
    %{spent: spent, due_at: due_at} = Map.fetch!(charges, base)
    interval = recharge_time(spell4)
    ticks = if due_at <= now, do: div(now - due_at, interval) + 1, else: 0
    spent = Kernel.max(spent - ticks * recharge_count(spell4), 0)

    refill(charges, spell4, spent, due_at + ticks * interval, now)
  end

  defp refill(charges, spell4, spent, due_at, now) do
    base = spell4.base_spell_id

    if spent == 0 do
      {Map.delete(charges, base), []}
    else
      entry = %{spent: spent, due_at: due_at, spell4_id: spell4.id}
      {Map.put(charges, base, entry), [schedule(base, due_at, now)]}
    end
  end

  defp schedule(base, due_at, now), do: {:schedule_recharge, due_at - now, base}
  defp recharge_count(spell4), do: Kernel.max(Map.get(spell4, :ability_recharge_count, 1) || 1, 1)

  @doc """
  ModifyAbilityCharges: add `delta` charges (up to the maximum; the recharge
  timer keeps running while still below it).
  """
  @spec add(map(), map(), integer()) :: {map(), list()}
  def add(charges, spell4, delta) do
    base = spell4.base_spell_id
    cap = max(spell4)

    case Map.get(charges, base) do
      %{spent: spent} = entry when cap > 0 and delta != 0 ->
        # A grant at a smaller cap still restores only the quantity it names.
        spent = spent |> Kernel.-(delta) |> Kernel.max(0) |> min(Kernel.max(spent, cap))

        charges =
          if spent == 0,
            do: Map.delete(charges, base),
            else: Map.put(charges, base, %{entry | spent: spent, spell4_id: spell4.id})

        {charges, [packet(spell4, count(charges, spell4))]}

      _ ->
        {charges, []}
    end
  end

  defp recharge_time(spell4),
    do: Kernel.max(Map.get(spell4, :ability_recharge_time, 0) || 0, 1000)

  @doc "ServerSpellAbilityCharges for a spell and count, as a caster action."
  @spec packet(map(), non_neg_integer()) :: tuple()
  def packet(spell4, count) do
    {:ok, writer} =
      ServerSpellAbilityCharges.write(
        %ServerSpellAbilityCharges{spell_id: spell4.base_spell_id, ability_charge_count: count},
        PacketWriter.new()
      )

    {:to_caster, :server_spell_ability_charges, PacketWriter.to_binary(writer)}
  end
end
