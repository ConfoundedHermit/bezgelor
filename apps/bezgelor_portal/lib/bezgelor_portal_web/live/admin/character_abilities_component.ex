defmodule BezgelorPortalWeb.Admin.CharacterAbilitiesComponent do
  @moduledoc """
  The abilities tab of the character page: a character's Limited Action Sets
  (the abilities on each, the tier each is held at), AMPs, stance, and the
  tier points and AMP power left.

  An admin with `characters.modify_abilities` can:

    * reset every set's AMPs, every set's ability tiers, or empty the sets;
    * unlock or lock the second to fourth action set;
    * set the bonus AMP power and bonus ability tier points on top of the level's;
    * unlock an inlaid AMP.

  An online character is changed through its zone, so its client is told at
  once (`BezgelorWorld.Portal.ability_command/2`); an offline one's stored
  state is edited. Every change is written to the audit log
  (`character.ability_*`). The player's own page shows the same read-only
  (`viewer: :player`).
  """
  use BezgelorPortalWeb, :live_component

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Portal

  @permission "characters.modify_abilities"
  @resets %{"amps" => :amps, "tiers" => :tiers, "sets" => :sets}

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:viewer, fn -> :admin end)
      |> assign_new(:notice, fn -> nil end)

    {:ok, load(socket)}
  end

  defp load(socket) do
    case Portal.ability_state(socket.assigns.character.id) do
      {:ok, summary, online?} -> assign(socket, summary: summary, online?: online?)
      {:error, _} -> assign(socket, summary: nil, online?: false)
    end
  end

  defp can_modify?(assigns), do: assigns.viewer == :admin and @permission in assigns.permissions

  @impl true
  def render(%{summary: nil} = assigns) do
    ~H"""
    <div class="alert alert-error">Could not load this character's action sets.</div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, can_modify: can_modify?(assigns))

    ~H"""
    <div id="abilities" class="space-y-4">
      <div class="flex flex-wrap items-center gap-3 text-sm">
        <span :if={@online? and @viewer == :admin} class="badge badge-success">Online: changes reach the client now</span>
        <span :if={not @online? and @viewer == :admin} class="badge badge-ghost">Offline: stored state is edited</span>
        <span :if={not @can_modify and @viewer == :admin} class="badge badge-warning">Read only (needs {permission()})</span>
      </div>

      <div :if={@notice} id="abilities-notice" class={"alert #{notice_class(@notice)} py-2"}>
        {elem(@notice, 1)}
      </div>

      <% active = Enum.find(@summary.sets, & &1.active?) %>
      <div class="stats shadow stats-vertical md:stats-horizontal">
        <div class="stat">
          <div class="stat-title">Active action set</div>
          <div class="stat-value text-2xl" id="active-set">{@summary.active + 1}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Stance</div>
          <div class="stat-value text-2xl" id="stance">{@summary.stance + 1} of {@summary.stances}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Ability tier points</div>
          <div class="stat-value text-2xl" id="tier-points">{active.tier_available} / {@summary.tier_points_total}</div>
          <div :if={@summary.tier_points_bonus > 0} class="stat-desc">{@summary.tier_points_bonus} bonus</div>
        </div>
        <div class="stat">
          <div class="stat-title">AMP power</div>
          <div class="stat-value text-2xl" id="amp-power">{active.amp_available} / {@summary.amp_power_total}</div>
          <div :if={@summary.amp_power_bonus > 0} class="stat-desc">{@summary.amp_power_bonus} bonus</div>
        </div>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <div :for={set <- @summary.sets} class="card bg-base-200" id={"set-#{set.spec}"}>
          <div class="card-body p-4 space-y-2">
            <h3 class="font-semibold flex items-center gap-2">
              Action set {set.spec + 1}
              <span :if={set.active?} class="badge badge-primary badge-sm">active</span>
              <span :if={not set.unlocked?} class="badge badge-ghost badge-sm">locked</span>
              <span :if={set.unlocked? and set.spec > 0 and not set.granted?} class="badge badge-ghost badge-sm">opened by level</span>
              <span :if={@can_modify and set.spec > 0 and set.granted?} class="ml-auto">
                <button class="btn btn-xs btn-outline" phx-click="lock_spec" phx-value-spec={set.spec} phx-target={@myself}>Lock</button>
              </span>
              <span :if={@can_modify and set.spec > 0 and not set.granted?} class="ml-auto">
                <button class="btn btn-xs btn-outline btn-success" phx-click="unlock_spec" phx-value-spec={set.spec} phx-target={@myself}>Unlock</button>
              </span>
            </h3>

            <p :if={set.abilities == []} class="text-sm text-base-content/50">No abilities.</p>
            <table :if={set.abilities != []} class="table table-xs">
              <thead><tr><th>Slot</th><th>Ability</th><th>Tier</th></tr></thead>
              <tbody>
                <tr :for={a <- set.abilities}>
                  <td>{a.slot + 1}</td>
                  <td>{a.name} <span class="text-xs text-base-content/50">({a.base})</span></td>
                  <td>{a.tier} / {a.max_tier}</td>
                </tr>
              </tbody>
            </table>
            <p class="text-xs text-base-content/60">
              {set.tier_spent} tier point(s) spent, {set.tier_available} left
            </p>

            <h4 class="text-sm font-medium">AMPs ({length(set.amps)}, {set.amp_used} power)</h4>
            <p :if={set.amps == []} class="text-sm text-base-content/50">None.</p>
            <ul :if={set.amps != []} class="text-sm">
              <li :for={amp <- set.amps}>
                {amp.name} <span class="badge badge-ghost badge-xs">{amp.category}</span> {amp.power}
              </li>
            </ul>

            <p :if={set.shortcuts != []} class="text-xs text-base-content/60">
              Action bar: {Enum.map_join(set.shortcuts, ", ", &"#{&1.slot + 1} #{&1.type} #{&1.object_id}")}
            </p>
          </div>
        </div>
      </div>

      <div :if={@summary.unlocked_amps != []} class="text-sm">
        <span class="font-medium">Inlaid AMPs unlocked:</span>
        {Enum.map_join(@summary.unlocked_amps, ", ", & &1.name)}
      </div>

      <div :if={@can_modify} class="card bg-base-200" id="ability-actions">
        <div class="card-body p-4 space-y-3">
          <h3 class="font-semibold">Actions</h3>
          <div class="flex flex-wrap gap-2">
            <button class="btn btn-sm btn-warning" phx-click="reset" phx-value-what="amps" phx-target={@myself} data-confirm="Take every AMP out of every action set?">Reset AMPs</button>
            <button class="btn btn-sm btn-warning" phx-click="reset" phx-value-what="tiers" phx-target={@myself} data-confirm="Reset every ability tier in every action set?">Reset tiers</button>
            <button class="btn btn-sm btn-error" phx-click="reset" phx-value-what="sets" phx-target={@myself} data-confirm="Empty every action set (the default returns for the first)?">Reset action sets</button>
          </div>
          <form method="post" phx-submit="set_bonus" phx-target={@myself} class="flex flex-wrap items-end gap-2" id="bonus-form">
            <label class="form-control">
              <span class="label-text text-xs">Bonus AMP power</span>
              <input type="number" min="0" name="power" value={@summary.amp_power_bonus} class="input input-bordered input-sm w-28" />
            </label>
            <label class="form-control">
              <span class="label-text text-xs">Bonus tier points</span>
              <input type="number" min="0" name="points" value={@summary.tier_points_bonus} class="input input-bordered input-sm w-28" />
            </label>
            <button class="btn btn-sm btn-primary" type="submit">Set</button>
          </form>
          <form method="post" phx-submit="unlock_amp" phx-target={@myself} class="flex items-end gap-2" id="unlock-amp-form">
            <label class="form-control">
              <span class="label-text text-xs">Unlock an inlaid AMP (EldanAugmentation id)</span>
              <input type="number" min="1" name="amp_id" class="input input-bordered input-sm w-28" />
            </label>
            <button class="btn btn-sm btn-primary" type="submit">Unlock</button>
          </form>
        </div>
      </div>
    </div>
    """
  end

  defp permission, do: @permission

  defp notice_class({:info, _}), do: "alert-success"
  defp notice_class({:error, _}), do: "alert-error"

  # -- events -------------------------------------------------------------------------------------

  @impl true
  def handle_event("reset", %{"what" => what}, socket) when is_map_key(@resets, what),
    do: execute(socket, {:reset, Map.fetch!(@resets, what)}, "ability_reset", %{what: what}, "Reset #{what}")

  def handle_event("unlock_spec", %{"spec" => spec}, socket),
    do: with_int(socket, spec, fn n -> execute(socket, {:unlock_spec, n}, "ability_unlock_spec", %{spec: n}, "Action set #{n + 1} unlocked") end)

  def handle_event("lock_spec", %{"spec" => spec}, socket),
    do: with_int(socket, spec, fn n -> execute(socket, {:lock_spec, n}, "ability_lock_spec", %{spec: n}, "Action set #{n + 1} locked") end)

  def handle_event("set_bonus", %{"power" => power, "points" => points}, socket) do
    with {p, ""} <- Integer.parse(power),
         {t, ""} <- Integer.parse(points),
         true <- p >= 0 and t >= 0 do
      submit_bonus(socket, p, t)
    else
      _ -> {:noreply, assign(socket, notice: {:error, "Enter whole numbers, 0 or more."})}
    end
  end

  def handle_event("unlock_amp", %{"amp_id" => id}, socket) do
    with_int(socket, id, fn n ->
      if match?({:ok, _}, BezgelorData.Amps.get(n)),
        do: execute(socket, {:unlock_amp, n}, "ability_unlock_amp", %{amp: n}, "AMP #{n} unlocked"),
        else: {:noreply, assign(socket, notice: {:error, "No such AMP."})}
    end)
  end

  # Compare with this view's loaded values so an untouched input cannot undo another edit.
  defp submit_bonus(
         %{assigns: %{summary: %{amp_power_bonus: old_power, tier_points_bonus: old_points}}} =
           socket,
         power,
         points
       ) do
    case {old_power != power, old_points != points} do
      {true, true} ->
        execute(
          socket,
          {:bonus, power, points},
          "ability_bonus",
          %{power: power, tier_points: points},
          "Bonus AMP power #{power} and tier points #{points} set"
        )

      {true, false} ->
        execute(
          socket,
          {:bonus_power, power},
          "ability_bonus",
          %{power: power},
          "Bonus AMP power #{power} set"
        )

      {false, true} ->
        execute(
          socket,
          {:bonus_tier_points, points},
          "ability_bonus",
          %{tier_points: points},
          "Bonus tier points #{points} set"
        )

      {false, false} ->
        {:noreply, socket |> load() |> assign(notice: {:info, "No bonus changes submitted."})}
    end
  end

  defp submit_bonus(socket, _power, _points),
    do:
      {:noreply, assign(socket, notice: {:error, "Could not load this character's action sets."})}

  defp with_int(socket, value, fun) do
    case Integer.parse(value) do
      {n, ""} -> fun.(n)
      _ -> {:noreply, assign(socket, notice: {:error, "Invalid number"})}
    end
  end

  defp execute(socket, command, action, details, done) do
    if can_modify?(socket.assigns) do
      character = socket.assigns.character

      case Portal.ability_command(character.id, command) do
        :ok ->
          Authorization.log_action(
            socket.assigns.admin,
            "character." <> action,
            "character",
            character.id,
            Map.put(details, :online, socket.assigns.online?)
          )

          {:noreply, socket |> load() |> assign(notice: {:info, done})}

        {:error, reason} ->
          {:noreply, assign(socket, notice: {:error, "Refused: #{inspect(reason)}"})}
      end
    else
      {:noreply, assign(socket, notice: {:error, "Not allowed (needs #{@permission})."})}
    end
  end
end
