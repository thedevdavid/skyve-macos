// Test assembly standing in for CitiesHarmony.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("1.0.8382.20803")]

namespace FixtureAssemblies
{
    public sealed class HarmonyMod : ICities.IUserMod
    {
        public string Name => "CitiesHarmony";
        public string Description => "Fixture test assembly";
    }
}
