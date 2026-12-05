case Minions.Accounts.AdminSeed.run() do
  {:ok, {:created, password}} ->
    IO.puts("Administrator created. Username: admin\nPassword: #{password}\nSave this password now; it will never be displayed again.")

  {:ok, :already_seeded} ->
    IO.puts("Administrator already seeded. Password unchanged.")

  {:error, _reason} ->
    raise "Could not seed administrator; check the database and whether the admin username is already taken"
end
