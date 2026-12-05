defmodule Minions.LocalGit.Paths do
  import Minions.Workflow.Store

  def canonical!(path), do: resolve(Path.split(Path.expand(path)), "/", 0)

  defp resolve(_, _, hops) when hops > 40,
    do: fail("symlink_loop", "Too many symbolic links in this path.")

  defp resolve([], current, _), do: current
  defp resolve(["/" | rest], _, hops), do: resolve(rest, "/", hops)

  defp resolve([part | rest], current, hops) do
    next = Path.join(current, part)

    case File.read_link(next) do
      {:ok, target} -> resolve(Path.split(Path.expand(target, current)) ++ rest, "/", hops + 1)
      {:error, :einval} -> resolve(rest, next, hops)
      {:error, _} -> fail("inaccessible_path", "Directory is missing or inaccessible: #{next}")
    end
  end

  def within?(path, root),
    do: path == root or String.starts_with?(path, String.trim_trailing(root, "/") <> "/")

  def allowed!(path) do
    canonical = canonical!(path)
    roots = all(Minions.Workflow.ScanRoot) |> Enum.filter(& &1.enabled)

    if not Enum.any?(roots, &within?(canonical, &1.path)),
      do: fail("outside_scan_roots", "This directory is outside the enabled scan roots.")

    canonical
  end
end
