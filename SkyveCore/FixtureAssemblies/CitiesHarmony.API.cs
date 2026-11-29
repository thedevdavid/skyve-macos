// Test assembly standing in for CitiesHarmony.API.dll: a library with no IUserMod, so a
// package's main DLL is not simply its first assembly.
[assembly: System.Reflection.AssemblyVersion("2.0.0.0")]

namespace FixtureAssemblies
{
    public static class HarmonyHelper
    {
        public static bool IsHarmonyInstalled => false;
    }
}
