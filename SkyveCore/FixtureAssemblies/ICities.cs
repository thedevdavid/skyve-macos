// A stand-in for the game's ICities assembly: just the interface a mod implements.
// Compiled only as a reference for the other test assemblies; never placed in a fixture.
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

namespace ICities
{
    public interface IUserMod
    {
        string Name { get; }
        string Description { get; }
    }
}
