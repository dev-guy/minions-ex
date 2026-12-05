defmodule Minions.Vault do
  use Cloak.Vault, otp_app: :minions
  @impl true
  def init(config) do
    key =
      case System.get_env("MINIONS_VAULT_KEY") do
        nil -> local_key()
        encoded -> Base.decode64!(encoded)
      end

    {:ok,
     Keyword.put(config, :ciphers,
       default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: key, iv_length: 12}
     )}
  end

  defp local_key do
    path = Application.get_env(:minions, :vault_key_path, Path.expand(".local/vault.key"))
    File.mkdir_p!(Path.dirname(path))
    File.chmod!(Path.dirname(path), 0o700)

    case File.open(path, [:write, :exclusive, :binary]) do
      {:ok, file} ->
        File.chmod!(path, 0o600)
        IO.binwrite(file, :crypto.strong_rand_bytes(32))
        File.close(file)

      {:error, :eexist} ->
        :ok
    end

    File.chmod!(path, 0o600)
    File.read!(path)
  end
end
