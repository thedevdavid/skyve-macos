// Test assembly standing in for SkyveMod.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("4.0.0.0")]

namespace FixtureAssemblies
{
    public sealed class SkyveUserMod : ICities.IUserMod
    {
        public string Name => "SkyveMod";
        public string Description => "Fixture test assembly";
    }
}
