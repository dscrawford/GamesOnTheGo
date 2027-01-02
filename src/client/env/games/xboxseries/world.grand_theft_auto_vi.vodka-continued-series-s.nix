# vodka-continued as a Series S, for a card the Series X fills: larp gives it
# 3977 MB of streamed textures and geometry, not 6236. The rest is that build's.
args:

let
  seriesX = import ./world.grand_theft_auto_vi.vodka-continued.nix args;
in
seriesX
// {
  title = "Grand Theft Auto VI (Vodka Continued, Series S)";
  args = [
    "{target}"
    "--"
    "--console"
    "series-s"
  ];
}
