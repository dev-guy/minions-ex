defmodule MinionsWeb.AshTypescriptRpcController do
  use MinionsWeb, :controller

  def run(conn, params) do
    result = AshTypescript.Rpc.run_action(:minions, conn, params)
    json(conn, result)
  end

  def validate(conn, params) do
    result = AshTypescript.Rpc.validate_action(:minions, conn, params)
    json(conn, result)
  end
end
