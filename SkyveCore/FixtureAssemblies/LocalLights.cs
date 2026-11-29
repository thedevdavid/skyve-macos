// Test assembly standing in for LocalLights.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("0.0.0.0")]

namespace FixtureAssemblies
{
    public sealed class LocalLightsUserMod : ICities.IUserMod
    {
        public string Name => "LocalLights";
        public string Description => "Fixture test assembly";
    }
}
