# ultrs-shaders, the shader translator tools/build_xlate.py publishes, built
# with nixpkgs' .NET 10 and stamped as deps_install.xlate_ok expects.
{
  buildDotnetModule,
  dotnetCorePackages,
  python3,
  src,
  version,
}:
buildDotnetModule {
  pname = "ultrs-shaders";
  inherit src version;
  projectFile = "third_party/shader_translator/ultrs-shaders.csproj";
  nugetDeps = ./deps.json;
  dotnet-sdk = dotnetCorePackages.sdk_10_0;
  dotnet-runtime = null;
  selfContainedBuild = true;
  executables = [ "ultrs-shaders" ];
  dotnetFlags = [
    # Relative to the project: its references build in the writable source copy.
    "-p:RyuSrc=../maxwell_shader"
    "-p:InvariantGlobalization=true"
  ];
  nativeBuildInputs = [ python3 ];
  postInstall = ''
    PYTHONPATH=tools python3 -c 'import deps_install; print(deps_install.xlate_stamp())' >$out/lib/ultrs-shaders/source.txt
  '';
}
