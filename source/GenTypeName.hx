import go.go.types.*;
import go.Syntax;
import go.Map;

class GenTypeName {
    public static function gen(obj:Object, getOutput:(name:String, ?isPackage:Bool)->GenOutput) {
        var type = TypeHelper.typeAs(obj, TypeName);
        var typeName = obj.name();
        var t = type.type();
        var reexport = type.isAlias() && Main.isReexport(t, typeName);
        if (reexport) {
            t = go.go.Types.unalias(t);
        }

        var out = getOutput(obj.name());
        var underlying = TypeHelper.getUnderlying(t);

        var resolvedTo = go.go.Types.unalias(t);
        if (resolvedTo == t && TypeHelper.isNamedType(resolvedTo)) {
            var named = TypeHelper.typeAs(resolvedTo, Named);
            resolvedTo = named.underlying();
        }

        out.paramStr = typeParamsStr(type.type());

        if (TypeHelper.isInterfaceType(underlying)) {
            var iface = TypeHelper.typeAs(underlying, Interface);
            out.isInterface = true;

            iface.complete();

            for (i in 0...iface.numMethods()) {
                var method = TypeHelper.typeAs(iface.method(i), Func);
                if (!method.exported()) {
                    continue;
                }

                var sig = method.signature().value;
                out.instanceFunctions.add(Main.docComment(Main.getDoc(typeName, method.name()), '    '));
                out.instanceFunctions.add('    ${Main.genFunc(method.name(), sig, false, false)}\n');
            }
        } else {
            if (type.isAlias() && (TypeHelper.isNamedType(resolvedTo) || TypeHelper.isBasicType(resolvedTo)) || TypeHelper.isSignature(resolvedTo)) {
                out.typedefStr = Main.genType(resolvedTo);
            }
            var isNamed = TypeHelper.isNamedType(t);
            var out = getOutput(obj.name());

            if (isNamed) {
                var named = TypeHelper.typeAs(t, Named);

                var methodSet = go.go.Types.newMethodSet(Syntax.code("types.NewPointer({0})", t));
                var seen = new Map<String, Bool>();
                for (i in 0...methodSet.len()) {
                    var method = TypeHelper.typeAs(methodSet.at(i).obj(), Func);
                    if (method.exported()) {
                        seen.set(Sanitize.name(Main.toHaxeCase(method.name())), true);
                    }
                }

                if (TypeHelper.isStructType(underlying)) {
                    out.isStruct = true;
                    addStructFields(underlying, out, seen);
                }

                var tp = named.typeParams();
                if (tp != null) {
                    out.paramStr = typeParamsStr(type.type());
                }

                for (i in 0...methodSet.len()) {
                    var sel = methodSet.at(i);
                    var method = TypeHelper.typeAs(sel.obj(), Func);

                    if (!method.exported()) {
                        continue;
                    }

                    var sig = method.signature().value;
                    out.instanceFunctions.add(Main.docComment(Main.getDoc(typeName, method.name()), '    '));
                    out.instanceFunctions.add('    ${Main.genFunc(method.name(), sig, false)}\n');
                }
            }
        }
    }

    static function typeParamsStr(t: go.go.types.Type): String {
        var tp: go.Pointer<go.go.types.TypeParamList> = null;
        if (TypeHelper.isNamedType(t)) {
            tp = TypeHelper.typeAs(t, Named).typeParams();
        } else if (TypeHelper.isAliasType(t)) {
            tp = TypeHelper.typeAs(t, Alias).typeParams();
        }

        if (tp == null) {
            return '';
        }

        var params = [];
        var tps = tp.value;
        for (i in 0...tps.len()) {
            params.push(Main.toPascalCase(tps.at(i).value.string()));
        }

        return params.length == 0 ? '' : '<' + params.join(', ') + '>';
    }

    static function addStructFields(t: go.go.types.Type, out: GenOutput, seen: Map<String, Bool>) {
        addStructFieldsRec(t, out, 0, seen);
    }

    static function addStructFieldsRec(t: go.go.types.Type, out: GenOutput, depth: Int, seen: Map<String, Bool>) {
        // guard against cyclic embeds e.g. mutual *T
        if (depth > 16) {
            return;
        }

        var struct = TypeHelper.typeAs(t, Struct);

        for (i in 0...struct.numFields()) {
            var field = TypeHelper.typeAs(struct.field(i), Var);
            var fname = field.name();
            var hname = Sanitize.name(Main.toHaxeCase(fname));
            if (!field.exported() || seen.exists(hname)) {
                continue;
            }
            seen.set(hname, true);

            var p = '${hname}: ${Main.genType(field.type())}';
            out.instanceVars.add('    @:native("${fname}") var ${p};\n');
            if (depth == 0) {
                out.ctorParams.push(p);
                out.ctorValues.push(getTypeDefaultValue(field.type()));
            }
        }

        for (i in 0...struct.numFields()) {
            var field = TypeHelper.typeAs(struct.field(i), Var);
            if (!field.embedded()) {
                continue;
            }
            var est = embeddedStructType(field.type());
            if (est != null) {
                addStructFieldsRec(est, out, depth + 1, seen);
            }
        }
    }

    static function getTypeDefaultValue(t:go.go.types.Type):String {
        var isNamed = false;
        untyped __go__("if _, ok := {0}.(*types.Named); ok { {1} = true }", t, isNamed);
        untyped __go__("if _, ok := {0}.(*types.Alias); ok { {1} = true }", t, isNamed);

        t.underlying();
        var s = "";
        untyped __go__("switch u := {0}.(type) {", t.underlying());
        untyped __go__("case *types.Pointer, *types.Slice, *types.Map, *types.Chan, *types.Signature, *types.Interface:"); 
            s = 'null';
        untyped __go__("case *types.Basic:");
            untyped __go__("switch u.Kind() {");
            untyped __go__("case types.UnsafePointer:");
                s = "null";
            untyped __go__("case types.Bool:");
                s = isNamed ? "cast false" : "false";
            untyped __go__("case types.String:");
                s = isNamed ? 'cast ""' : '""';
            untyped __go__("case types.Float32, types.Float64:");
                s = isNamed ? 'cast 0.0' : '0.0';
            untyped __go__("default:");
                untyped __go__("_ = u");
                s = isNamed ? "cast 0" : "0";
            untyped __go__("}");
        untyped __go__("case *types.TypeParam:");
        untyped __go__("}");
        return s;
    }

    static function embeddedStructType(t: go.go.types.Type): go.go.types.Type {
        if (t.string().charAt(0) == "*") {
            t = TypeHelper.typeAs(t, Pointer).elem();
        }

        var u = TypeHelper.getUnderlying(t);
        return TypeHelper.isStructType(u) ? u : null;
    }
}