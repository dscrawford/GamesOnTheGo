# danstick's 360 clones, read the way GOTG's GameCube layout walks them
# (L = LB, R = RB, Z = RT), for aurora, which reads L/R off the triggers and Z
# off RB. Only danstick's own lines; every other pad keeps its mapping.
/,danstick Player [0-9]+,/ {
  s/,leftshoulder:/,@l@:/
  s/,lefttrigger:/,leftshoulder:/
  s/,@l@:/,lefttrigger:/
  s/,rightshoulder:/,@r@:/
  s/,righttrigger:/,rightshoulder:/
  s/,@r@:/,righttrigger:/
}
