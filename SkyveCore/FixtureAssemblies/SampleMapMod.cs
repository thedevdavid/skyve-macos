// Test assembly standing in for SampleMapMod.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("4.4.7.0")]

namespace FixtureAssemblies
{
    public sealed class SampleMapUserMod : ICities.IUserMod
    {
        public string Name => "SampleMapMod";
        public string Description => "Fixture test assembly";
    }
}
