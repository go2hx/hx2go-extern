import sys.io.File;
import sys.FileSystem;
import haxe.io.Path;
import haxe.crypto.Md5;
import go.Syntax;
import go.Map;
using StringTools;


import go.go.types.Slice as SliceType;
import go.go.types.Array as ArrayType;
import go.go.types.Pointer as PointerType;
import go.go.types.Signature;
import go.go.types.Func;
import go.go.types.Var;
import go.go.types.Named;
import go.go.types.Interface;
import go.go.types.Alias;
import go.go.types.Struct;
import go.go.types.Chan as ChanType;

import go.golang_org.x.tools.go.Packages;
import go.golang_org.x.tools.go.packages.Package;
import go.golang_org.x.tools.go.packages.Config;
import go.golang_org.x.tools.go.packages.LoadMode;

import go.go.Doc;
import go.go.doc.Value as DocValue;
import go.go.doc.Func as DocFunc;
import go.Pointer;
import go.Os;
import go.Go;
import go.haxe.HxArray;
import go.haxe.HxDynamic;
import go.Reflect;

using StringTools;

class Main {

    public static var topLevelName: String = "go";
    public static var modDir: String = null;
    public static var currentLib: String = null;

    // documentation for the current package, keyed by name (see docKey), rebuilt per package
    public static var docPackage: String = "";
    public static var docs: Map<String, String> = new Map();

    static inline function docKey(owner: String, name: String): String {
        return owner == "" ? name : owner + "." + name;
    }

    public static function genConstType(c: go.Pointer<go.go.types.Const>): String {
        if (c.value.type().string() != "untyped int") {
            return genType(c.value.type());
        }

        var val = c.value.val();
        var i64 = go.go.Constant.int64Val(val);
        if (i64.p1) {
            return i64.p0 >= go.Math.minInt32 && i64.p0 <= go.Math.maxInt32 ? "go.GoInt" : "go.Int64";
        }

        return go.go.Constant.uint64Val(val).p1 ? "go.UInt64" : "Float";
    }
    
    public static function getDoc(owner: String, name: String): String {
        var k = docKey(owner, name);
        return docs.exists(k) ? docs[k] : "";
    }

    public static function docComment(doc: String, indent: String): String {
        doc = doc == null ? "" : doc.trim();
        if (doc == "") return "";
        var buf = new StringBuf();
        buf.add('${indent}/**\n');
        for (line in doc.split("\n")) {
            buf.add('${indent}    ${line.split("*/").join("* /").rtrim()}\n');
        }
        buf.add('${indent}**/\n');
        return buf.toString();
    }

    static function addDoc(owner: String, name: String, doc: String): Void {
        if (doc == null || doc.trim() == "") return;
        docs[docKey(owner, name)] = doc.trim();
    }

    static function addValueDocs(values: go.Slice<go.Pointer<DocValue>>, owner: String): Void {
        if (values == null) return;
        for (i in 0...values.length) {
            var v = values[i].value;
            if (v.names == null) continue;
            for (n in 0...v.names.length) addDoc(owner, v.names[n], v.doc);
        }
    }

    static function addFuncDocs(funcs: go.Slice<go.Pointer<DocFunc>>, owner: String): Void {
        if (funcs == null) return;
        for (i in 0...funcs.length) {
            var f = funcs[i].value;
            addDoc(owner, f.name, f.doc);
        }
    }

    static function buildDocIndex(entry: Pointer<Package>): Void {
        docPackage = "";
        docs = new Map();

        var files = entry.value.syntax;
        var fset = entry.value.fset;
        if (files == null || fset == null) return;

        var pkgPtr = Doc.newFromFiles(fset, files, entry.value.pkgPath).tuple().result;
        if (pkgPtr == null) return;
        var pkg = pkgPtr.value;

        docPackage = pkg.doc == null ? "" : pkg.doc.trim();

        addFuncDocs(pkg.funcs, "");
        addValueDocs(pkg.consts, "");
        addValueDocs(pkg.vars, "");

        if (pkg.types != null) {
            for (i in 0...pkg.types.length) {
                var t = pkg.types[i].value;
                addDoc("", t.name, t.doc);
                // consts/vars/funcs grouped under a type declaration
                addValueDocs(t.consts, "");
                addValueDocs(t.vars, "");
                addFuncDocs(t.funcs, "");
                addFuncDocs(t.methods, t.name);
            }
        }
    }


    static function stripVersionQuery(lib: String): String {
        var at = lib.indexOf("@");
        if (at == -1) return lib;
        var slash = lib.indexOf("/", at);
        return slash == -1 ? lib.substr(0, at) : lib.substr(0, at) + lib.substr(slash);
    }

    public static function toHaxeCaseWithUnderscore(input: String): String {
        if (input.charAt(0) == input.charAt(0).toLowerCase())
            return "_" + input;
        return toHaxeCase(input);
    }

    public static function toHaxeCase(input: String): String {
        return input == input.toUpperCase() ? input : input.charAt(0).toLowerCase() + input.substr(1);
    }

    public static function toPascalCase(input: String): String {
        input = Sanitize.fixIdent(input);
        var first = input.charAt(0);
        var isLetter = (first >= "a" && first <= "z") || (first >= "A" && first <= "Z");
        if (!isLetter) {
            return "T" + input;
        }
        return first.toUpperCase() + input.substr(1);
    }

    static var initLibs = [];
    static var stdGenBool = false;
    static var fileBool = false;
    static var genFilePath: String = null;
    static var modDirBool = false;
    public static var cgoBool = false;
    static var excludeLibs: Map<String, Bool> = new Map();
    static var prebuiltLibs: Map<String, Bool> = new Map();

    public static function main() {
        var args = Sys.args();
        if (args.length < 2) {
            Sys.println("Usage: hx2go-extern [-stdgen] [-cgo] [-genfile <file>] -moddir <dir with go.mod> <lib>... <output> <cwd>");
            Sys.exit(1);
        }
        for (arg in args.copy()) {
            // values
            if (fileBool && genFilePath == null) {
                genFilePath = arg;
                args.remove(arg);
                continue;
            }
            if (modDirBool && modDir == null) {
                modDir = arg;
                args.remove(arg);
                continue;
            }
            // keys
            switch arg {
                case "-stdgen", "--stdgen":
                    stdGenBool = true;
                    Sys.println("stdgen enabled");
                    args.remove(arg);
                case "-genfile", "--genfile":
                    fileBool = true;
                    args.remove(arg);
                case "-moddir", "--moddir":
                    modDirBool = true;
                    args.remove(arg);
                case "-cgo", "--cgo":
                    cgoBool = true;
                    args.remove(arg);
            }
        }
        // last arg is the output directory
        Sys.setCwd(args.pop());
        var output = args.pop();
        // pull args from a file
        if (fileBool) {
            var lines = File.getContent(genFilePath).split("\n");
            // first line is a version marker
            lines.shift();
            var libs = [];
            for (line in lines) {
                var lib = StringTools.trim(line);
                if (lib == "" || lib.startsWith("#")) continue;
                libs.push(lib);
            }
            if (stdGenBool) {
                // generate every package
                args = libs;
            } else {
                for (lib in libs) {
                    // generate locally
                    if (isSyscall(lib)) 
                        continue;
                    excludeLibs[lib] = true;
                    prebuiltLibs[lib] = true;
                }
            }
        }
        // add wildcard import to every import
        initLibs = args.map(lib -> lib.endsWith("/...") ? lib : lib + "/...");
        genLibs(initLibs.copy(), output);
    }

    static function isSyscall(lib: String): Bool {
        return lib.split("/")[0] == "syscall";
    }

    public static function canReference(lib: String): Bool {
        return prebuiltLibs.exists(lib) || willGenerate(lib);
    }

    public static function willGenerate(lib: String): Bool {
        if (excludeLibs.exists(lib)) {
            return false;
        }
        var parts = lib.split("/");
        if (stdGenBool && isSyscall(lib)) {
            return false;
        }
        if (parts.contains("internal")) {
            return false;
        }

        if (stdGenBool && (!parts.contains("term") && !parts.contains("tools") && parts.contains("golang.org"))) {
            return false;
        }
        return true;
    }

    
    // handle net/http.CookieJar vs net/http/cookiejar
    static var haxeTypeNameCache: Map<String, String> = new Map();
    static var generatedTypeNames: Map<String, Bool> = new Map();
    static var reexports: Map<String, String> = new Map();

    static function typeKey(t: go.go.types.Type): String {
        return go.go.Types.typeString(t, null);
    }

    static function isGenericAlias(t: go.go.types.Type): Bool {
        return TypeHelper.isAliasType(t) && TypeHelper.typeAs(t, Alias).typeParams() != null;
    }

    static function preferReexport(path: String, current: String, original: String): Bool {
        var matches = path.endsWith(original);
        return matches == current.endsWith(original) ? path < current : matches;
    }

    static function isHidden(t: go.go.types.Type): Bool {
        if (!TypeHelper.isNamedType(t)) {
            return false;
        }

        var pkg = TypeHelper.typeAs(t, Named).obj().value.pkg();
        return pkg != null && !canReference(pkg.value.path());
    }

    public static function isReexport(t: go.go.types.Type, name: String): Bool {
        var target = go.go.Types.unalias(t);
        if (!isHidden(target)) {
            return false;
        }

        var key = typeKey(target);
        return reexports.exists(key) && reexports[key] == currentLib + "." + name;
    }

    static function recordScopeNames(entry: Pointer<Package>): Void {
        var lib = entry.value.pkgPath;
        var scope = entry.value.types.value.scope().value;
        for (name in scope.names()) {
            Syntax.typeSwitch(scope.lookup(name),
                TypeSwitch.typeCase((tn: Pointer<go.go.types.TypeName>) -> {
                    var className = toPascalCase(name);
                    while (generatedTypeNames.exists(lib + "\t" + className.toLowerCase())) {
                        className += "_";
                    }
                    haxeTypeNameCache[lib + "\t" + name] = className;
                    generatedTypeNames[lib + "\t" + className.toLowerCase()] = true;

                    if (tn.value.isAlias() && tn.value.exported() && willGenerate(lib) && !isGenericAlias(tn.value.type())) {
                        var target = go.go.Types.unalias(tn.value.type());
                        if (isHidden(target)) {
                            var key = typeKey(target);
                            var path = lib + "." + name;
                            var original = "." + TypeHelper.typeAs(target, Named).obj().value.name();
                            if (!reexports.exists(key) || preferReexport(path, reexports[key], original)) {
                                reexports[key] = path;
                            }
                        }
                    }
                })
            );
        }
    }

    static function libGeneratesTypeName(lib: String, className: String): Bool {
        return generatedTypeNames.exists(lib + "\t" + className.toLowerCase());
    }

    public static function haxeTypeName(lib: String, name: String): String {
        var cached = haxeTypeNameCache[lib + "\t" + name];
        return cached != "" ? cached : toPascalCase(name);
    }

    static function isGeneratableType(t: go.go.types.Type): Bool {
        if (TypeHelper.isNamedType(t)) {
            var named = TypeHelper.typeAs(t, Named);
            var pkg = named.obj().value.pkg();
            if (pkg == null) {
                return true;
            }
            if (named.obj().value.exported()) {
                return true;
            }
            return willGenerate(pkg.value.path());
        }

        var s = t.string();

        if (s.startsWith("*")) {
            return isGeneratableType(TypeHelper.typeAs(t, PointerType).elem());
        }

        if (s.startsWith("[]")) {
            return isGeneratableType(TypeHelper.typeAs(t, SliceType).elem());
        }

        if (s.startsWith("chan ")) {
            return isGeneratableType(TypeHelper.typeAs(t, ChanType).elem());
        }

        return true;
    }

    static function genLibs(libs: Array<String>, output: String): Void {
        if (modDir == null) {
            Sys.println("missing -moddir [dir]/go.mod");
            Sys.exit(1);
        }

        var cachePath = Path.join([output, ".hx2go_extern_cache"]);
        var topLevelOut = Path.join([output, topLevelName]);
        var cacheKey = topLevelCacheKey(libs);
        if (FileSystem.exists(topLevelOut) && FileSystem.exists(cachePath) && File.getContent(cachePath) == cacheKey) {
            return;
        }

        // temp work around for func fields (Logf, ParseFile) hitting a wrong nil cast
        var configPtr: Pointer<Config> = null;
        untyped __go__(
            "{0} = &packages.Config{ Mode: packages.NeedName | packages.NeedTypes | packages.NeedTypesInfo | packages.NeedSyntax | packages.NeedFiles | packages.NeedImports | packages.NeedDeps, Dir: {1}, Tests: false, Env: append(os.Environ(), \"CGO_ENABLED=1\") }",
            configPtr, modDir
        );

        if (!cgoBool) {
            untyped __go__('{0}.BuildFlags = []string{"-compiled=false"}', configPtr);
        }

        // go get accepts module@version, but Packages.load does not
        var loadLibs = libs.map(stripVersionQuery);
        var entries = Packages.load(configPtr, ...loadLibs).sure();

        var all: Map<String, Pointer<Package>> = new Map();
        for (entry in entries) {
            collectPkgs(entry, all);
        }

        for (lib in all.keys()) {
            recordScopeNames(all[lib]);
        }

        for (lib in all.keys()) {
            if (willGenerate(lib)) {
                genPackage(all[lib], output);
            }
        }

        Os.mkdirAll(output, Syntax.code("0775")).sure();
        File.saveContent(cachePath, cacheKey);
    }

    static function topLevelCacheKey(libs: Array<String>): String {
        var sorted = libs.copy();
        sorted.sort((a, b) -> a < b ? -1 : (a > b ? 1 : 0));
        var goMod = File.getContent(Path.join([modDir, "go.mod"]));
        var platform = (Sys.getEnv("GOOS") ?? "") + "/" + (Sys.getEnv("GOARCH") ?? "");
        return Md5.encode(sorted.join("\n") + goMod + (cgoBool ? "+cgo" : "-cgo") + platform);
    }

    static function collectPkgs(entry: Pointer<Package>, all: Map<String, Pointer<Package>>): Void {
        var lib = entry.value.pkgPath;
        if (all.exists(lib) || entry.value.types == null) {
            return;
        }

        all[lib] = entry;

        if (entry.value.imports == null) {
            return;
        }

        for (dep in entry.value.imports.keys()) {
            collectPkgs(entry.value.imports[dep], all);
        }
    }

    static function genPackage(entry: Pointer<Package>, output: String): Void {
        var lib = entry.value.pkgPath;
        currentLib = lib;

        // skip regenerating an already existing package
        var checkSumPath = Path.join([getPackageDir(output, topLevelName, lib), ".hx2go_cache"]);
        var prevCheckSum = FileSystem.exists(checkSumPath) ? File.getContent(checkSumPath) : "";
        var checkSum = Cache.getPackageCheckSum(entry);
        if (prevCheckSum == checkSum) {
            return;
        } else {
            Os.mkdirAll(Path.directory(checkSumPath), Syntax.code("0775")).sure();
            File.saveContent(checkSumPath, checkSum);
        }
        Sys.println('generating "$lib"');

        buildDocIndex(entry);

        var outputs: Map<String, GenOutput> = new Map();

        function getOutput(name: String, isPackage: Bool = false): GenOutput {
            if (isPackage) {
                // package name matches the last path segment: class goes in the parent dir,
                // otherwise (e.g. ebiten/v2, generic-list-go = "list") it goes in the package dir
                name = name == lib.split("/").pop() ? "@package" : "@holder:" + name;
            }

            if (!outputs.exists(name)) {
                outputs[name] = {
                    staticFunctions: new StringBuf(),
                    instanceFunctions: new StringBuf(),
                    staticVars: new StringBuf(),
                    instanceVars: new StringBuf(),
                    consts: new StringBuf(),
                    paramStr: '',
                    isInterface: false,
                    isStruct: false,
                    ctorParams: [],
                    ctorValues: [],
                    typedefStr: null
                };
            }

            return outputs[name];
        }

        var scope = entry.value.types.value.scope().value;

        for (name in scope.names()) {
            var obj = scope.lookup(name);

            untyped __go__("switch {0}.(type) {", obj); // this is so bad :[
            untyped __go__("case *types.TypeName:");
                GenTypeName.gen(obj, getOutput);
            untyped __go__("case *types.Func:"); {
                if (!obj.exported()) {
                    continue;
                }
                var func = TypeHelper.typeAs(obj, Func);
                var sig = func.signature().value;
                var recv = sig.recv();
                var buf = getOutput(entry.value.name, true).staticFunctions;

                // var typeParams = sig.typeParams().value;
                var params = sig.params()?.value ?? null;
                var results = sig.results()?.value ?? null;
                var varadic = sig.variadic();

                buf.add(docComment(getDoc("", name), '    '));
                buf.add('    ' + genFunc(name, sig, recv == null) + '\n');
            }

            untyped __go__("case *types.Var:"); {
                if (!obj.exported()) {
                    continue;
                }
                var v = TypeHelper.typeAs(obj, Var);
                if (!isGeneratableType(v.type())) {
                    continue;
                }

                var buf = getOutput(entry.value.name, true).staticVars;
                var name = v.name();
                var type = v.type();

                buf.add(docComment(getDoc("", name), '    '));
                buf.add('    @:native("${name}") static var ${Sanitize.name(toHaxeCaseWithUnderscore(name))}: ${genType(type)};\n');
            }

            untyped __go__("case *types.Const:"); {
                var c = TypeHelper.typeAs(obj, go.go.types.Const);

                if (!c.exported()) {
                    continue;
                }

                var buf = getOutput(entry.value.name, true).consts;
                var name = c.name();

                buf.add(docComment(getDoc("", name), '    '));
                buf.add('    @:native("${name}") static final ${Sanitize.name(toHaxeCaseWithUnderscore(name))}: ${genConstType(c)};\n');
            }

            untyped __go__("default:"); {
                // trace(Reflect.typeOf(obj).string());
            }

            untyped __go__("}");
            // trace(obj.name(), obj.type().string());
        }

        for (file in outputs.keys()) {
            var buf = new StringBuf();
            var out = outputs[file];
            var isPkg = false;
            var isHolder = false;
            var relLib = lib;

            if (file.startsWith("@holder:")) {
                file = file.substr("@holder:".length);
                isHolder = true;
            }

            if (file == "@package") {
                var parts = lib.split("/");
                file = (parts.pop() : String);
                relLib = parts.join("/");
                isPkg = true;
            }

            // if os.File and os.file add "_" suffix to unexported type variant
            var className = isPkg || isHolder ? toPascalCase(file) : haxeTypeName(lib, file);
            // don't overwrite a same-named type in this package (package list has type List)
            if (isHolder && libGeneratesTypeName(lib, className)) {
                className += "_";
            }
            if (className != file) {
                // the parent's types own the directory this package class lands in
                if (isPkg && libGeneratesTypeName(relLib, className)) {
                    className += "_";
                }
                // unexported empty, skip
                // if (out.instanceFunctions.toString() == "" && out.instanceVars.toString() == "") {
                //     continue;
                // }
            }
            var pkgName = topLevelName + (relLib.length > 0 ? "." + Sanitize.packagePath(relLib) : "");

            // recursive typedef, avoid collision
            if (out.typedefStr == className) {
                out.typedefStr = switch className {
                    case "String": "std.String";
                    case "Bool": "StdTypes.Bool";
                    case "Float": "StdTypes.Float";
                    case _: out.typedefStr;
                }
            }

            buf.add('package $pkgName;\n');
            buf.add('\n');
            var declDoc = isPkg ? docPackage : getDoc("", file);
            buf.add(docComment(declDoc, ''));
            if (out.isStruct == true) {
                buf.add('@:structInit\n');
            }
            var packageName = entry.value.name;
            buf.add('@:go.Type({ name: "${file}", instanceName: "${packageName}.${file}", imports: ["${lib}"] })\n');
            buf.add('extern ${out.isInterface || out.typedefStr != null ? "typedef" : "class"} ${className}${out.paramStr}${out.isInterface || out.typedefStr != null ? " = " : " "}');

            if (out.typedefStr != null) {
                if (out.instanceFunctions.toString() != "") {
                    var methodsTypeName = className + "Methods" + out.paramStr;

                    buf.add('haxe.extern.EitherType<${out.typedefStr}, {\n');
                    buf.add(out.instanceFunctions.toString());
                    if (out.staticFunctions.length > 0 || out.instanceFunctions.length > 0) buf.add("\n");
                    buf.add("}>");
                }else{
                    buf.add(out.typedefStr);
                }
                buf.add(";");
            } else {
                buf.add('{\n\n');
                buf.add(out.consts.toString());
                if (out.consts.length > 0) buf.add('\n');
                buf.add(out.staticVars.toString());
                buf.add(out.instanceVars.toString());
                if (out.staticVars.length > 0 || out.instanceVars.length > 0) buf.add('\n');
                if (out.isStruct) {
                    var ctorParams = out.ctorParams.copy();
                    for (i in 0...ctorParams.length) {
                        var value = out.ctorValues[i];
                        if (value == "") {
                            continue;
                        }
                        ctorParams[i] += "=" + value;
                    }
                    buf.add('    function new(${ctorParams.join(", ")});\n\n');
                }

                buf.add(out.staticFunctions.toString());
                buf.add(out.instanceFunctions.toString());
                if (out.staticFunctions.length > 0 || out.instanceFunctions.length > 0) buf.add("\n");
                buf.add("}");
            }

            var dir = '${output}/${topLevelName}/${Sanitize.packageDir(relLib)}';

            Os.mkdirAll(dir, Syntax.code("0775")).sure();
            Os.writeFile('$dir/${className}.hx', cast buf.toString(), Syntax.code("0666")).sure();
        }
    }

    static function getPackageDir(output:String, topLevelName:String, relLib:String) {
        return '${output}/${topLevelName}/${Sanitize.packageDir(relLib)}';
    }

    public static function genFunc(name: String, sig: Signature, topLevel:Bool, closure: Bool = false) {
        var recv = sig.recv();
        var params = sig.params()?.value ?? null;
        var results = sig.results()?.value ?? null;
        var varadic = sig.variadic();

        var params = genTuple(params, varadic);
        var meta = "";

        if (results.len() > 1 && !isResultType(results) && !closure) {
            var names = [];
            var unnamed = 0;

            for (idx in 0...results.len()) {
                var name = results.at(idx).value.name();
                if (name == "" || name == "_") {
                    name = 'p${unnamed++}';
                }

                names.push('"${Sanitize.name(name)}"');
            }

            meta = '@:go.Tuple(${names.join(", ")}) ';
        }

        if (!closure) {
            meta += '@:native("${name}") ';
        }

        var tParams = sig.typeParams() != null ? sig.typeParams().value : null;
        var tParamsStr = '';

        if (tParams != null){
            var tParamsLocal = [];
            for (i in 0...tParams.len()) {
                tParamsLocal.push(toPascalCase(tParams.at(i).value.string()));
            }

            tParamsStr = '<' + tParamsLocal.join(", ") + '>';
        }
        
        return '${meta}${topLevel && !closure ? "static " : ""}${closure ? "" : 'function ${Sanitize.name(toHaxeCaseWithUnderscore(name))}'}${tParamsStr}(${params.join(", ")})${closure ? ' -> ' : ': '}${results.len() == 0 ? "Void" :('(' + genResults(results) + ')')}${closure ? "" : ";"}';
    }

    static function isResultType(args:go.go.types.Tuple) {
        return args.len() == 2 && args.at(1).value.type().string() == "error";
    }

    static function genResults(args:go.go.types.Tuple) {
        if (args.len() > 1) {
            if (isResultType(args)) {
                return 'go.Result<${genType(args.at(0).value.type())}>';
            }

            return 'go.Tuple<{ ' + genTuple(args, false, false).join(", ") + ' }>';
        }else{
            return genTuple(args, false, true).join(", ");
        }
    }

    static function genTuple(args:go.go.types.Tuple, varadic: Bool = false, ret: Bool = false) {
        var items = [];
        var idx = 0;

        for (i in 0...args.len()) {
            var isLastArg = i == args.len() - 1;

            var v = args.at(i).value;
            var n = v.name();
            if (n == "" || n == "_") {
                n = 'p${idx++}';
            }

            items.push(
                if (ret) genType(v.type());
                else if (varadic && isLastArg) n + ": haxe.Rest<" + genType(TypeHelper.typeAs(v.type(), SliceType).elem()) + ">";
                else Sanitize.name(n) + ": " + genType(v.type())
            );
        }

        return items;
    }

    static function resolvePath(path: String): String {
        var lastSlash = path.lastIndexOf("/");
        var pkgPath = lastSlash == -1 ? "" : path.substr(0, lastSlash);
        var rest = lastSlash == -1 ? path : path.substr(lastSlash + 1);
        var dotIdx = rest.lastIndexOf(".");
        var pkgBase = rest.substr(0, dotIdx);
        var typeName = rest.substr(dotIdx + 1);
        var fullPkgPath = pkgPath.length > 0 ? '${pkgPath}/${pkgBase}' : pkgBase;

        // excluded packages that are derived from non excluded ones, are treated as Dynamic
        if (!canReference(fullPkgPath)) {
            return "Dynamic";
        }

        return '${topLevelName}.${Sanitize.packagePath(fullPkgPath)}.${haxeTypeName(fullPkgPath, typeName)}';
    }
    
    static function qualifyString(): String {
        var lib = currentLib;
        while (lib != null && lib != "") {
            if (libGeneratesTypeName(lib, "String")) {
                return "std.String";
            }

            var slash = lib.lastIndexOf("/");
            lib = slash == -1 ? null : lib.substr(0, slash);
        }
        
        return "String";
    }

    public static function genType(t: go.go.types.Type): String {
        if (TypeHelper.isAliasType(t) && TypeHelper.typeAs(t, Alias).typeArgs() != null) {
            t = go.go.Types.unalias(t);
        }

        var s = t.string();
        var tParamStr = '';

        if (TypeHelper.isNamedType(t)) {
            var namedObj = TypeHelper.typeAs(t, Named).obj();
            if (namedObj != null) {
                var pkg = namedObj.value.pkg();
                if (pkg != null && !canReference(pkg.value.path())) {
                    var key = typeKey(t);
                    return reexports.exists(key) ? resolvePath(reexports[key]) : "Dynamic";
                }
            }
        }

        if (TypeHelper.isNamedType(t) && TypeHelper.typeAs(t, Named).typeArgs() != null) {
            var typeParams = TypeHelper.typeAs(t, Named).typeArgs().value;
            var typeParamStrs = [];
            for (i in 0...typeParams.len()) {
                typeParamStrs.push(genType(typeParams.at(i)));
            }

            var typeParamStart = s.indexOf('[');
            var typeParamEnd = s.lastIndexOf(']');
            if (typeParamStart != -1 && typeParamEnd != -1 && typeParamEnd > typeParamStart) {
                s = s.substr(0, typeParamStart) + s.substr(typeParamEnd + 1);
            }

            tParamStr = '<' + typeParamStrs.join(", ") + '>';
        }

        if (s.startsWith("untyped ")) {
            s = s.substr(8);
        }

        if (s.startsWith("invalid type")) {
            return "Dynamic";
        }

        if (TypeHelper.isInterfaceType(t) && !TypeHelper.isNamedType(t)) {
            var iface = TypeHelper.typeAs(t, Interface);
            if (iface.numMethods() == 0) {
                return "Dynamic" + tParamStr;
            }

            return "Dynamic" + tParamStr;
        }

        var q = switch s {
            case "error": "go.Error";
            case "string": qualifyString();
            case "bool": "Bool";
            case "any": "Dynamic";

            case "int": "go.GoInt";
            case "int64": "go.Int64";
            case "int32": "go.Int32";
            case "int16": "go.Int16";
            case "int8": "go.Int8";

            case "uint": "go.GoUInt";
            case "uint64": "go.UInt64";
            case "uint32": "go.UInt32";
            case "uint16": "go.UInt16";
            case "uint8": "go.UInt8";

            case "float": "Float"; // can happen in the case of untyped types apparently
            case "float64": "Float";
            case "float32": "go.Float32";
            case "float16": "go.Float16";

            case "byte": "go.Byte";
            case "rune": "go.Rune";

            case "uintptr": "go.UIntPtr";
            case "complex128": "go.Complex128";
            case "complex64": "go.Complex64";
            case "comparable": "go.Comparable";

            case _ if (s.substr(0, 7) == "chan<- "): 'go.Chan<${genType(TypeHelper.typeAs(t, ChanType).elem())}>';
            case _ if (s.substr(0, 5) == "chan "): 'go.Chan<${genType(TypeHelper.typeAs(t, ChanType).elem())}>';
            case _ if (s.substr(0, 7) == "<-chan "): 'go.Chan<${genType(TypeHelper.typeAs(t, ChanType).elem())}>';
            case _ if (s.substr(0, 2) == "[]"): 'go.Slice<${genType(TypeHelper.typeAs(t, SliceType).elem())}>';
            case _ if (s.substr(0, 1) == "*"): 'go.Pointer<${genType(TypeHelper.typeAs(t, PointerType).elem())}>';

            case _ if (s.replace(" ", "").startsWith("struct{")): {
                // TODO: generate struct type
                'Dynamic';
            }

            case _ if (s.startsWith("map[")): {
                var keyType = TypeHelper.typeAs(t, go.go.types.Map).key();
                var elemType = TypeHelper.typeAs(t, go.go.types.Map).elem();
                'go.Map<${genType(keyType)}, ${genType(elemType)}>';
            }

            case _ if (s.startsWith('func')): {
                var sig = TypeHelper.typeAs(t, Signature);
                genFunc('', sig, false, true);
            }

            case _ if (TypeHelper.isArrayType(t)): {
                var arr = TypeHelper.typeAs(t, ArrayType);
                'go.GoArray<${genType(arr.elem())}, ${arr.len()}>';
            }

            case _ if (TypeHelper.isTypeParamType(t)): {
                var sliceElem = TypeHelper.typeParamSliceElem(t);
                if (sliceElem != null) {
                    'go.Slice<${genType(sliceElem)}>';
                } else {
                    toPascalCase(s);
                }
            }
            case _ if (s.contains(".")): resolvePath(s);
            case _: s;
        }

        if (q.charAt(0) == "~") {
            q = "Dynamic";
        }

        return q + tParamStr;
    }
}

interface ElemType {
    public function elem():go.go.types.Type;
}
