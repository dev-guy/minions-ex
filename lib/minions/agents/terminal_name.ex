defmodule Minions.Agents.TerminalName do
  @moduledoc "Friendly terminal names that avoid names already in use."

  @adjectives ~w(
    Agile Amber Ambling Astral Autumn Azure Bold Bouncy Brave Breezy Bright Brisk
    Bubbly Calm Candid Careful Cheerful Clever Cloudy Coral Cosmic Cozy Crisp Curious
    Dapper Daring Dawn Dazzling Dewy Dreamy Dusky Eager Earnest Electric Emerald Fair
    Fearless Ferny Fiery Fleet Floral Fluffy Foggy Friendly Frosty Gentle Giddy Golden
    Graceful Grand Green Happy Hardy Hazy Honeyed Hopeful Humble Hungry Icy Indigo
    Jade Jaunty Jolly Jovial Keen Kind Lively Lucky Lunar Merry Mighty Misty Mellow
    Nimble Noble Orange Patient Peaceful Plucky Polite Quiet Radiant Rapid Rosy Royal
    Rustic Sandy Serene Shiny Silent Silver Sleepy Smooth Snug Snowy Solar Sparkly
    Spirited Spry Starry Steady Stellar Still Stormy Sunny Swift Teal Tender Tidy Tiny
    Toasty Tranquil Velvet Verdant Vibrant Violet Wandering Warm Wild Windy Wise Witty
  )
  @nouns ~w(
    Acorn Albatross Alder Alpaca Anchor Antelope Apple Archipelago Aspen Aster Badger
    Bamboo Bay Beacon Bear Beaver Birch Bison Blossom Bluebird Bobcat Boulder Brook
    Buffalo Bumblebee Butterfly Cactus Canyon Cardinal Cedar Chapter Chickadee Clover
    Cobra Comet Compass Condor Coral Cosmos Coyote Crane Cricket Cypress Dahlia Dawn
    Deer Dolphin Dove Dragonfly Dune Eagle Echo Elm Falcon Feather Fern Finch Firefly
    Flamingo Forest Fox Galaxy Garden Gazelle Gecko Glacier Glade Goose Harbor
    Hawk Hazel Hedgehog Heron Hilltop Horizon Hummingbird Ibex Iris Island Jaguar
    Jasmine Jay Juniper Kestrel Kingfisher Koala Lagoon Lake Lark Lantern Laurel Leaf
    Lemur Leopard Lilac Lily Linden Lotus Lynx Magnolia Maple Marmot Meadow Meteor
    Minnow Moon Moose Moss Mountain Narwhal Nebula Newt Oak Ocean Ocelot Orchid
    Oriole Otter Owl Panda Panther Papaya Pebble Pelican Penguin Petrel Pine Planet
    Plum Puffin Quail Quokka Rabbit Raccoon Raven Redwood Reef River Robin Sable
    Salamander Sandpiper Sequoia Skylark Sparrow Spruce Starling Stoat Summit Sunflower
    Swallow Swift Sycamore Tanager Thistle Thrush Tiger Toucan Turtle Valley Violet
    Walnut Warbler Waterfall Willow Wombat Wonder Woodpecker Wren Yak Zephyr
  )

  def generate(existing_names) do
    existing = MapSet.new(existing_names, &String.downcase/1)
    names = for adjective <- @adjectives, noun <- @nouns, do: "#{adjective} #{noun}"
    available = Enum.reject(names, &MapSet.member?(existing, String.downcase(&1)))

    case available do
      [] -> suffixed_name(Enum.random(names), existing)
      names -> Enum.random(names)
    end
  end

  defp suffixed_name(base, existing) do
    Stream.iterate(2, &(&1 + 1))
    |> Stream.map(&"#{base} #{&1}")
    |> Enum.find(&(not MapSet.member?(existing, String.downcase(&1))))
  end
end
