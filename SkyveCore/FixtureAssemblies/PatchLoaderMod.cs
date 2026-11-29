// Test assembly standing in for PatchLoaderMod.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("2.2.0.36265")]

namespace FixtureAssemblies
{
    public sealed class PatchLoaderUserMod : ICities.IUserMod
    {
        public string Name => "PatchLoaderMod";
        public string Description => "Fixture test assembly";
    }
}
