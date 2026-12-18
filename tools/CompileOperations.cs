using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.Loader;
using System.Collections.Generic;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;

// Run each side in a separate process. Never copy game or workshop binaries into the mod.
class Check
{
    static int Main(string[] args)
    {
        var (game, lua, mod, side) = (args[0], args[1], args[2], args[3]);
        var paths = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        foreach (var dir in new[] {game, Path.Combine(lua, "Windows", side)})
        foreach (var path in Directory.EnumerateFiles(dir, "*.dll"))
        {
            try { paths[AssemblyName.GetAssemblyName(path).Name] = path; }
            catch (BadImageFormatException) { }
        }
        paths.Remove(side == "Client" ? "DedicatedServer" : "Barotrauma");
        AssemblyLoadContext.Default.Resolving += (ctx, name) =>
            paths.TryGetValue(name.Name, out var path) ? ctx.LoadFromAssemblyPath(path) : null;
        return Compile(mod, side, paths, Path.Combine(lua, "Content", "Publicized", "Windows"), args.Length > 4 ? args[4] : null);
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    static int Compile(string mod, string side, Dictionary<string,string> paths, string publicized, string outputDir)
    {
        var plugin = Assembly.LoadFrom(paths["LuaCsForBarotraumaPlugin" + side]);
        var manager = plugin.GetType("Barotrauma.LuaCs.PluginManagementService", true);
        object Field(string name) => manager.GetField(name, BindingFlags.NonPublic | BindingFlags.Static).GetValue(null);
        var parse = (CSharpParseOptions)Field("ScriptParseOptions");
        var options = (CSharpCompilationOptions)Field("CompilationOptions");
        if (options.OptimizationLevel != OptimizationLevel.Release || !parse.PreprocessorSymbolNames.Contains(side.ToUpperInvariant()))
            throw new Exception("Unexpected LuaCs compilation settings");
        var trees = new List<SyntaxTree> { (SyntaxTree)Field("BaseAssemblyImports") };
        var convert = manager.GetMethod("DoSourceCodeTextCompatibilityPass", BindingFlags.NonPublic | BindingFlags.Instance);
        var instance = RuntimeHelpers.GetUninitializedObject(manager);
        foreach (var folder in new[] { "Shared", side })
        {
            var dir = Path.Combine(mod, "CSharp", folder);
            if (!Directory.Exists(dir)) continue;
            foreach (var file in Directory.EnumerateFiles(dir, "*.cs", SearchOption.AllDirectories).OrderBy(p => p))
            {
                var text = (string)convert.Invoke(instance, new object[] { File.ReadAllText(file) });
                trees.Add(CSharpSyntaxTree.ParseText(text, parse, Path.GetRelativePath(mod, file)));
            }
        }
        if (trees.Count <= 1) throw new Exception("Missing CSharp sources");
        // Same binder settings as LuaCs 1.0.125 AssemblyLoader.CompileScriptAssembly.
        typeof(CSharpCompilationOptions).GetProperty("TopLevelBinderFlags", BindingFlags.NonPublic | BindingFlags.Instance)
            .SetValue(options, 37748738u);
        var refs = paths.Select(entry => {
            string path = entry.Value;
            if (entry.Key is "Barotrauma" or "DedicatedServer" or "BarotraumaCore")
            {
                path = Path.Combine(publicized, entry.Key + ".dll");
                if (AssemblyName.GetAssemblyName(path).Version != AssemblyName.GetAssemblyName(entry.Value).Version)
                    throw new Exception("Version mismatch for " + entry.Key);
            }
            return MetadataReference.CreateFromFile(path);
        });
        var compilation = CSharpCompilation.Create("TsmHarborValidation", trees, refs, options);
        using var output = new MemoryStream();
        var result = compilation.Emit(output);
        foreach (var d in result.Diagnostics.Where(d => d.Severity >= DiagnosticSeverity.Warning))
            Console.WriteLine(d);
        Console.WriteLine($"{side} {options.OptimizationLevel} Roslyn {typeof(CSharpCompilation).Assembly.GetName().Version} files={trees.Count-1} errors={result.Diagnostics.Count(d=>d.Severity==DiagnosticSeverity.Error)} warnings={result.Diagnostics.Count(d=>d.Severity==DiagnosticSeverity.Warning)}");
        if (!result.Success) return 1;
        var asm = Assembly.Load(output.ToArray());
        var type = asm.GetType("TsmHarbor.Ledger", true);
        var instanceLedger = Activator.CreateInstance(type);
        type.GetMethod("Save").Invoke(instanceLedger, null);
        Console.WriteLine($"Loaded {asm.GetTypes().Length} types");
        if (outputDir != null)
        {
            using var test = new FileStream(Path.Combine(outputDir, side+".dll"), FileMode.CreateNew);
            output.Position = 0;
            output.CopyTo(test);
        }
        return 0;
    }
}
