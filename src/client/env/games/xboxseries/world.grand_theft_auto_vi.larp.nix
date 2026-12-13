# RT off: cold cache (59 K pipelines) hits the title's int3.
{ base, ... }:

base
// {
  title = "Grand Theft Auto VI (Larp)";
  env = base.env // {
    LARP_RT = "0";
  };
}
