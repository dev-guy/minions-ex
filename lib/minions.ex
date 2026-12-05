defmodule Minions do
  @moduledoc """
  Minions keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @doc "The application name shown in titles and the header, from `config :minions, :app_name`."
  def app_name, do: Application.fetch_env!(:minions, :app_name)

  @doc "The Linear workspace slug for ticket links, saved in Settings → Linear."
  def linear_workspace, do: Minions.Integrations.Linear.workspace()
end
