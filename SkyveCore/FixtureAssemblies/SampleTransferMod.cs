// Test assembly standing in for SampleTransferMod.dll. Only its metadata matters: assembly name, version
// and an ICities.IUserMod implementation.
[assembly: System.Reflection.AssemblyVersion("3.1.41.22779")]

namespace FixtureAssemblies
{
    public sealed class SampleTransferUserMod : ICities.IUserMod
    {
        public string Name => "SampleTransferMod";
        public string Description => "Fixture test assembly";
    }
}
