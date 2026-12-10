defmodule BezgelorDb.WriteBehind.Writer do
  @moduledoc """
  One character's writer (`BezgelorDb.WriteBehind`): runs the character's
  queued jobs in order, a batch at a time, retrying a failed one with backoff.

  A **batch** is the queued jobs from the first one on, up to `batch_max_jobs`
  (50) or `batch_max_ms` (250 ms) of work, run in one `Repo.transaction`, so
  the disk is flushed once for all of them. Currency and inventory each get
  separate batches so a writer releases those row locks before starting a
  different kind of write. The jobs' own transactions join the batch.
  When a job in the batch fails (`{:error, _}`, `:error`, a raise, an
  exit, or a `Repo.rollback` of its own), the batch is rolled back and its
  jobs run again one at a time, each in a transaction of its own, the failed
  one with the retries of `BezgelorDb.WriteBehind`: one bad write never holds
  up or drops the others. A job's `:after` callback, its removal from the
  queue, the `:written` telemetry and the replies to `flush/3` all come after
  the commit, never inside the transaction. Every transaction starts with
  `SET LOCAL synchronous_commit TO OFF` unless `async_commit` is false.

  The jobs are in `BezgelorDb.WriteBehind.Tables`, not in this process, so
  nothing is lost when a writer stops or crashes. A writer with nothing to do
  for `idle_ms` stops: it registers as draining, unregisters its name, runs
  whatever was queued in between and exits. A writer started for the same
  character meanwhile waits for it to exit before running anything, so a
  character's jobs never run out of order.
  """

  use GenServer, restart: :transient, shutdown: 30_000

  alias BezgelorDb.Repo
  alias BezgelorDb.WriteBehind
  alias BezgelorDb.WriteBehind.Tables

  require Logger

  # How far a batch got: `{seq of the last job it reached, jobs reached}`.
  @reached :bezgelor_write_behind_reached

  def start_link(opts) do
    character_id = Keyword.fetch!(opts, :character_id)

    GenServer.start_link(__MODULE__, opts,
      name: {:via, Registry, {WriteBehind.registry(), character_id}}
    )
  end

  @doc "How long a writer may take, once told to stop, to write what is queued (ms)."
  @spec shutdown_ms() :: non_neg_integer()
  def shutdown_ms, do: child_spec(character_id: 0).shutdown

  @impl true
  def init(opts) do
    character_id = Keyword.fetch!(opts, :character_id)
    Process.flag(:trap_exit, true)
    Process.put(:bezgelor_write_behind_writer, true)
    # Database ownership in tests (the sandbox follows $callers).
    Process.put(:"$callers", Keyword.get(opts, :callers, []))
    Logger.metadata(character_id: character_id, service: :write_behind)

    blocked =
      case Registry.lookup(WriteBehind.registry(), {:draining, character_id}) do
        [{pid, _}] when pid != self() -> Process.monitor(pid)
        _ -> nil
      end

    s = WriteBehind.settings()

    state = %{
      character_id: character_id,
      waiters: [],
      attempts: 0,
      backoff: false,
      # After a failed batch: one job at a time up to (and with) this seq.
      single_until: nil,
      blocked: blocked,
      settings: s
    }

    send(self(), :poke)
    {:ok, state}
  end

  @impl true
  def handle_info(:poke, state), do: run(state)

  def handle_info(:retry, state), do: run(%{state | backoff: false})

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{blocked: ref} = state),
    do: run(%{state | blocked: nil})

  def handle_info(:timeout, state) do
    if Tables.count(state.character_id) == 0 and state.waiters == [] and state.blocked == nil,
      do: drain_and_stop(state),
      else: run(state)
  end

  def handle_info(_msg, state), do: idle(state)

  @impl true
  def handle_call({:flush, tags}, from, state) do
    if Tables.pending?(state.character_id, tags) do
      run(%{state | waiters: [{from, tags} | state.waiters]})
    else
      {:reply, :ok, state, idle_ms(state)}
    end
  end

  @impl true
  def terminate(_reason, state) do
    # Shutdown: write what is queued before the Repo goes (bounded by the child's shutdown).
    if state.blocked == nil, do: run_all(state)
    :ok
  end

  # -- running ----------------------------------------------------------------------

  # Run the next batch, then come back through the mailbox (new jobs, flushes) for the rest.
  defp run(%{blocked: ref} = state) when ref != nil, do: {:noreply, state}
  defp run(%{backoff: true} = state), do: {:noreply, state}

  defp run(state) do
    case Tables.first_job(state.character_id) do
      nil ->
        state |> reply_waiters() |> idle()

      {seq, job} ->
        state = next(state, seq, job) |> reply_waiters()
        unless state.backoff, do: send(self(), :poke)
        {:noreply, state}
    end
  end

  defp idle(state), do: {:noreply, state, idle_ms(state)}
  defp idle_ms(state), do: state.settings[:idle_ms]

  # One job at a time up to the job a failed batch reached; a batch otherwise.
  defp next(%{single_until: until} = state, seq, job) when is_integer(until) and seq <= until,
    do: step(state, seq, job)

  defp next(state, seq, job), do: batch(%{state | single_until: nil}, seq, job)

  # -- batches ----------------------------------------------------------------------

  defp batch(state, seq, job) do
    started = now()
    Process.put(@reached, {seq, 1})

    outcome =
      transaction(state, fn ->
        state |> collect({seq, job}, [], 1, started) |> Enum.reverse()
      end)

    {reached, n} = Process.delete(@reached)

    case outcome do
      {:ok, done} ->
        finish(state, done)

      {:error, reason} ->
        Logger.warning(
          "[WriteBehind] a batch of #{n} writes for character #{state.character_id} failed, " <>
            "running them one at a time: #{inspect(reason, limit: 8)}"
        )

        %{state | single_until: reached}
    end
  end

  # Inside the batch's transaction: run the jobs from `{seq, job}` on, up to the cap.
  defp collect(state, {seq, job}, done, n, started) do
    cid = state.character_id
    Process.put(@reached, {seq, n})

    entry =
      if Tables.superseded?(cid, seq, job.key) do
        {seq, job, :superseded, 0}
      else
        t0 = now()

        # Each job in a nested transaction: a job that rolled back one of its own
        # comes back as an error here, before another query runs on the
        # connection (DBConnection disconnects on a query in a rolled-back transaction).
        case Repo.transaction(fn -> ok_or_rollback(attempt(job)) end) do
          {:ok, :ok} -> {seq, job, :ok, now() - t0}
          {:error, reason} -> Repo.rollback({job.what, reason})
        end
      end

    done = [entry | done]

    if n >= state.settings[:batch_max_jobs] or now() - started >= state.settings[:batch_max_ms] do
      done
    else
      with {_, next_job} = next <- Tables.next_job(cid, seq),
           true <- lock_group(job.tag) == lock_group(next_job.tag) do
        collect(state, next, done, n + 1, started)
      else
        _ -> done
      end
    end
  end

  # Foreground writes can hold the character row before acquiring wallet and
  # inventory locks. Do not carry either lock into a job that could wait on
  # the character (including a foreign-key check) or take the other lock.
  defp lock_group(:currency), do: :currency
  defp lock_group(:inventory), do: :inventory
  defp lock_group(_tag), do: :other

  # After the commit: take the jobs off the queue, run their callbacks, report them.
  defp finish(state, done) do
    cid = state.character_id
    committed = now()
    size = length(done)

    Enum.each(done, fn
      {seq, job, :superseded, _took} ->
        Tables.delete_job(cid, seq)
        call_after(job, :superseded)

      {seq, job, :ok, took} ->
        Tables.delete_job(cid, seq)
        call_after(job, :ok)
        written(job, cid, took, committed, size)
    end)

    %{state | attempts: 0}
  end

  defp written(job, cid, took, committed, size) do
    :telemetry.execute(
      [:bezgelor_db, :write_behind, :written],
      %{duration_ms: took, lag_ms: committed - job.queued_at},
      %{tag: job.tag, character_id: cid, what: job.what, batch_size: size}
    )
  end

  # -- one job at a time --------------------------------------------------------------

  # One job: skip it if superseded, else attempt it in a transaction of its own;
  # retry or drop it on failure.
  defp step(state, seq, job) do
    cid = state.character_id

    if Tables.superseded?(cid, seq, job.key) do
      Tables.delete_job(cid, seq)
      call_after(job, :superseded)
      state
    else
      started = now()

      result = transaction(state, fn -> ok_or_rollback(attempt(job)) end)

      case result do
        {:ok, :ok} ->
          took = now() - started
          Tables.delete_job(cid, seq)
          call_after(job, :ok)
          written(job, cid, took, now(), 1)
          %{state | attempts: 0}

        {:error, reason} ->
          failed(state, seq, job, reason)
      end
    end
  end

  defp failed(state, seq, job, reason) do
    cid = state.character_id
    attempts = state.attempts + 1
    max = state.settings[:max_attempts]

    if attempts >= max do
      Logger.error(
        "[WriteBehind] #{job.what} for character #{cid} dropped after #{attempts} attempts: #{inspect(reason, limit: 8)}"
      )

      Tables.delete_job(cid, seq)
      call_after(job, {:error, reason})

      :telemetry.execute([:bezgelor_db, :write_behind, :dropped], %{count: 1}, %{
        tag: job.tag,
        character_id: cid,
        what: job.what,
        reason: reason
      })

      %{state | attempts: 0}
    else
      delay =
        min(
          state.settings[:base_backoff_ms] * Integer.pow(2, attempts - 1),
          state.settings[:max_backoff_ms]
        )

      Logger.warning(
        "[WriteBehind] #{job.what} for character #{cid} failed (attempt #{attempts}/#{max}), retrying in #{delay} ms: #{inspect(reason, limit: 8)}"
      )

      :telemetry.execute([:bezgelor_db, :write_behind, :retried], %{count: 1}, %{
        tag: job.tag,
        character_id: cid,
        what: job.what
      })

      Process.send_after(self(), :retry, delay)
      %{state | attempts: attempts, backoff: true}
    end
  end

  # -- transactions -------------------------------------------------------------------

  # `Repo.transaction/1` with asynchronous commit (unless `async_commit: false`).
  # Overlay clears asked for inside it (`WriteBehind.clear_overlay/3` from a job)
  # wait for the commit, and are forgotten on a rollback (the job runs again).
  # Never raises: `{:ok, value}` or `{:error, reason}`; `{:error, :rollback}` when
  # a job rolled back a transaction of its own and returned as if it had not.
  defp transaction(state, fun) do
    WriteBehind.defer_overlay_clears()

    result =
      try do
        Repo.transaction(fn ->
          if state.settings[:async_commit],
            do: Repo.query!("SET LOCAL synchronous_commit TO OFF")

          fun.()
        end)
      rescue
        error -> {:error, Exception.message(error)}
      catch
        :exit, reason -> {:error, {:exit, reason}}
        :throw, value -> {:error, {:throw, value}}
      end

    WriteBehind.end_deferred_overlay_clears(match?({:ok, _}, result))
    result
  end

  defp ok_or_rollback(:ok), do: :ok
  defp ok_or_rollback({:error, reason}), do: Repo.rollback(reason)

  @doc false
  # Run a job's function: `:ok` or `{:error, reason}`.
  def attempt(job) do
    case job.fun.() do
      {:error, reason} -> {:error, reason}
      :error -> {:error, :error}
      _ -> :ok
    end
  rescue
    error -> {:error, Exception.message(error)}
  catch
    :exit, reason -> {:error, {:exit, reason}}
    :throw, value -> {:error, {:throw, value}}
  end

  defp call_after(%{after: nil}, _result), do: :ok

  defp call_after(%{after: fun}, result) do
    fun.(result)
  rescue
    error -> Logger.warning("[WriteBehind] after-callback failed: #{Exception.message(error)}")
  end

  defp reply_waiters(%{waiters: []} = state), do: state

  defp reply_waiters(state) do
    {done, waiting} =
      Enum.split_with(state.waiters, fn {_from, tags} ->
        not Tables.pending?(state.character_id, tags)
      end)

    Enum.each(done, fn {from, _} -> GenServer.reply(from, :ok) end)
    %{state | waiters: waiting}
  end

  # Every queued job now, without backoff (shutdown, the last run before an idle stop).
  defp run_all(state) do
    case Tables.first_job(state.character_id) do
      nil ->
        reply_waiters(state)

      {seq, job} ->
        state = next(state, seq, job)

        if state.backoff do
          Process.sleep(min(state.settings[:base_backoff_ms] * state.attempts, 1_000))
          run_all(%{state | backoff: false})
        else
          run_all(state)
        end
    end
  end

  # Idle: hand the name over (a new writer waits for this one), then run whatever
  # was queued while the name was still ours, and stop.
  defp drain_and_stop(state) do
    registry = WriteBehind.registry()
    Registry.register(registry, {:draining, state.character_id}, nil)
    Registry.unregister(registry, state.character_id)
    state = run_all(state)
    {:stop, :normal, %{state | blocked: :stopped}}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
