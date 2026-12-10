// Test assembly standing in for Cupertino.dll. Its metadata matters (assembly name, version and an
// ICities.IUserMod implementation), and so does its embedded resource: build.sh embeds
// Cupertino.fixcatalog.json under that name, as Cupertino embeds its fix catalog.
[assembly: System.Reflection.AssemblyVersion("0.9.7.14")]

namespace FixtureAssemblies
{
    public sealed class CupertinoUserMod : ICities.IUserMod
    {
        public string Name => "Cupertino";
        public string Description => "Fixture test assembly";
    }
}
