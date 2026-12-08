class Sanitize {
    static var sanitizeList = [
     	"abstract",
     	"break",
     	"case",
     	"cast",
     	"catch",
     	"class",
     	"continue",
     	"default",
     	"do",
     	"else",
     	"enum", 
     	"extends",
     	"extern",
     	"false",
     	"final",
     	"for",
     	"function",
     	"if",
     	"implements",
     	"import",
     	"in",
     	"interface",
     	"inline",
     	"is",
     	"macro",
     	"new",
     	"null",
	 	"operator",
     	"override",
     	"package",
     	"private",
     	"public",
     	"return",
     	"static",
     	"super",
     	"switch",
     	"this",
     	"throw",
     	"true",
     	"try",
     	"typedef",
     	"untyped",
     	"using",
     	"var",
     	"while",
     	"from",
     	"to",
     	"dynamic",
    ];

    public static function name(name: String): String {
        name = fixIdent(name);
        return if (sanitizeList.contains(name)) {
            "_" + name;
        }else{
            name;
        }
    }

    // deterministic and collision free unicode to asci by way of hex
    public static function fixIdent(s: String): String {
        var buf = new StringBuf();
        for (i in 0...s.length) {
            var c = StringTools.fastCodeAt(s, i);
            var isLower = c >= "a".code && c <= "z".code;
            var isUpper = c >= "A".code && c <= "Z".code;
            var isDigit = c >= "0".code && c <= "9".code;
            var ok = isLower || isUpper || c == "_".code || (i > 0 && isDigit);
            if (ok) {
                buf.addChar(c);
            } else {
                buf.add("_u");
                buf.add(StringTools.hex(c));
            }
        }
        var r = buf.toString();
        return r == "" ? "_" : r;
    }

    public static function segment(seg: String): String {
        seg = seg.split(".").join("_");
        seg = seg.split("-").join("_");
		
        var c = StringTools.fastCodeAt(seg, 0);
        if (c >= "0".code && c <= "9".code) {
            seg = "pkg" + seg;
        }
        return seg;
    }

    public static function packagePath(path: String): String {
        return path.split("/").map(Sanitize.segment).join(".").toLowerCase();
    }

    public static function packageDir(path: String): String {
        return path.split("/").map(Sanitize.segment).join("/").toLowerCase();
    }
}
