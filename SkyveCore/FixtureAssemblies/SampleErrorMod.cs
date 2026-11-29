// Test assembly standing in for SampleErrorMod.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

namespace FixtureAssemblies
{
    public sealed class SampleErrorUserMod : ICities.IUserMod
    {
        public string Name => "SampleErrorMod";
        public string Description => "Fixture test assembly";
    }
}
