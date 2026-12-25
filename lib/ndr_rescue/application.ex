defmodule NdrRescue.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      NdrRescueWeb.Telemetry,
      # Shared TMS rate limiter (30 req/min incl. retries) for every adapter.
      {NdrRescue.Tms.RateLimiter,
       [name: NdrRescue.Tms.RateLimiter, rate: Application.get_env(:ndr_rescue, :tms_rate, {30, 60_000})]},
      NdrRescue.Repo,
      {DNSCluster, query: Application.get_env(:ndr_rescue, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: NdrRescue.PubSub},
      # Start a worker by calling: NdrRescue.Worker.start_link(arg)
      # {NdrRescue.Worker, arg},
      # Start to serve requests, typically the last entry
      NdrRescueWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: NdrRescue.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    NdrRescueWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
