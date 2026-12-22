# The overlay's settings table (docs/overlay-settings.md), rendered into every
# environment as share/gotg/settings.json. These rows are gamescope's: root
# window CARDINALs it reads on every Xwayland server it runs, so the overlay
# sets them on the game's display. Values are gamescope 3.16's enums
# (src/main.hpp GamescopeUpscaleFilter/Scaler; steamcompmgr.cpp
# handle_property_notify), and the rows only show where gamescope is.
# `observe` is what `gotg qa --settings` expects a choice to change in a
# frame: the picture's bbox, its colors, or nothing it can see (the default).
let
  gamescope = atom: values: {
    apply = {
      via = "gamescope";
      inherit atom values;
    };
    read.via = "gamescope";
  };
  choice = value: label: { inherit value label; };
in
{
  rows = [
    (
      {
        id = "video.scaler";
        section = "Video";
        label = "Scaling";
        observe = "bbox";
        choices = [
          (choice "auto" "Auto")
          (choice "fit" "Fit")
          (choice "integer" "Integer")
          (choice "fill" "Fill")
          (choice "stretch" "Stretch")
        ];
        default = "auto";
      }
      // gamescope "GAMESCOPE_NEW_SCALING_SCALER" {
        auto = 0;
        integer = 1;
        fit = 2;
        fill = 3;
        stretch = 4;
      }
    )
    (
      {
        id = "video.filter";
        section = "Video";
        label = "Filter";
        observe = "colors";
        choices = [
          (choice "linear" "Smooth")
          (choice "nearest" "Sharp")
          (choice "fsr" "FSR")
          (choice "nis" "NIS")
          (choice "pixel" "Pixel")
        ];
        default = "linear";
      }
      // gamescope "GAMESCOPE_NEW_SCALING_FILTER" {
        linear = 0;
        nearest = 1;
        fsr = 2;
        nis = 3;
        pixel = 4;
      }
    )
    (
      {
        id = "video.sharpness";
        section = "Video";
        label = "FSR sharpness";
        # gamescope's 0 is the sharpest and 20 the softest; its default is 2.
        choices = [
          (choice "0" "Most")
          (choice "2" "High")
          (choice "5" "Medium")
          (choice "10" "Low")
          (choice "20" "Least")
        ];
        default = "2";
      }
      // gamescope "GAMESCOPE_FSR_SHARPNESS" {
        "0" = 0;
        "2" = 2;
        "5" = 5;
        "10" = 10;
        "20" = 20;
      }
    )
    (
      {
        id = "video.fps_limit";
        section = "Video";
        label = "Frame limit";
        choices = [
          (choice "off" "Off")
          (choice "30" "30")
          (choice "40" "40")
          (choice "60" "60")
        ];
        default = "off";
      }
      // gamescope "GAMESCOPE_FPS_LIMIT" {
        off = 0;
        "30" = 30;
        "40" = 40;
        "60" = 60;
      }
    )
  ];
}
