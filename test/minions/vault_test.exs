defmodule Minions.VaultTest do
  use ExUnit.Case, async: true

  # Cloak's CTR ciphers don't authenticate ciphertext, so the vault must only know AES-GCM.
  test "the vault's only cipher is AES-GCM" do
    assert [default: {Cloak.Ciphers.AES.GCM, opts}] = ciphers()
    assert opts[:tag] == "AES.GCM.V1"
  end

  test "ciphertext in the CTR format is not decrypted" do
    [default: {_, opts}] = ciphers()

    {:ok, ciphertext} =
      Cloak.Ciphers.AES.CTR.encrypt("secret", tag: "AES.CTR.V1", key: opts[:key])

    assert {:error, %Cloak.MissingCipher{}} = Minions.Vault.decrypt(ciphertext)
  end

  test "values round-trip through AES-GCM" do
    {:ok, ciphertext} = Minions.Vault.encrypt("secret")

    assert {:ok, "secret"} = Minions.Vault.decrypt(ciphertext)
  end

  defp ciphers do
    {:ok, config} = Cloak.Vault.read_config(:"#{Minions.Vault}.Config")
    config[:ciphers]
  end
end
