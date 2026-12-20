// cluster-fmt v2.0.0 - Pure-Cluster Data, Query, Tabular CSV & Source Code Formatter

import std.fs
import std.strbuf
import std.sysutil
import src.ast
import src.json_codec
import src.csv_codec
import src.doc_cld
import src.query
import src.csv_analytics
import src.code_fmt
import src.yaml_codec

struct FmtOptions:
    mode: string       // format, validate, query, diff, stats, summary, freq, sort, join, stream
    input_path: string
    input_path2: string
    from_fmt: string   // auto, json, csv, cld, yaml, cl
    to_fmt: string     // same, json, csv, cld, ndjson, yaml
    query_expr: string
    out_path: string
    cols_list: string
    by_col: string
    on_col: string
    indent: int
    indent_set: int
    minify: int
    sort_keys: int
    lenient: int
    delim: int
    has_header: int
    raw_strings: int
    raw_out: int
    desc_sort: int
    num_sort: int
    head_n: int
    tail_n: int
    in_place: int
    check_only: int
    json_out: int
    quiet: int
    show_help: int
    show_version: int
    err: string

fn default_options() -> FmtOptions:
    return FmtOptions(
        mode: "format", input_path: "", input_path2: "", from_fmt: "auto", to_fmt: "same",
        query_expr: "", out_path: "", cols_list: "", by_col: "", on_col: "",
        indent: 2, indent_set: 0, minify: 0, sort_keys: 0, lenient: 0,
        delim: 44, has_header: 1, raw_strings: 0, raw_out: 0,
        desc_sort: 0, num_sort: 0, head_n: 0, tail_n: 0,
        in_place: 0, check_only: 0, json_out: 0, quiet: 0,
        show_help: 0, show_version: 0, err: ""
    )

fn print_usage():
    println("cluster-fmt v2.0.0 - Pure-Cluster Data, Query, CSV Analytics & Code Formatter")
    println("")
    println("Usage:")
    println("  cluster-fmt <file> [options]            Format/convert JSON, CSV, YAML, .cld, or .cl/.zk")
    println("  cluster-fmt validate <file> [--lenient] Validate syntax with line/col error reporting")
    println("  cluster-fmt query <file> <expr>         Run jq-style pipeline (select, map, sort_by, sum...)")
    println("  cluster-fmt stream <file.ndjson> [expr] Stream NDJSON line-by-line in O(1) memory")
    println("  cluster-fmt summary <file.csv|json>     Per-column stats (type, nulls, unique, min/max/mean)")
    println("  cluster-fmt freq <file.csv|json> <col>  Value frequency table for column")
    println("  cluster-fmt sort <file> --by <col>      Sort rows (--desc, --numeric)")
    println("  cluster-fmt join <a.csv> <b.csv> --on <col>  Inner hash-join two tables")
    println("  cluster-fmt diff <fileA> <fileB>        Structural diff between two data files")
    println("  cluster-fmt stats <file> [--json]       Node, key, and depth statistics")
    println("  cluster-fmt                             (interactive wizard)")
    println("")
    println("Options:")
    println("  -f, --to <json|csv|cld|yaml|ndjson>     Target output format")
    println("  --from <auto|json|csv|cld|yaml|cl>      Force input format")
    println("  -i, --indent <N>                        Indent spaces (default: 2 data, 4 .cl)")
    println("  -m, --minify                            Compact single-line JSON output")
    println("  --sort-keys                             Sort object keys alphabetically")
    println("  --lenient                               Allow // /* */ comments & trailing commas in JSON")
    println("  -d, --delimiter <ch>                    CSV delimiter ('tab' for TSV, default: ',')")
    println("  --no-header / --raw-strings             CSV header/type options")
    println("  --cols <c1,c2,...>                      Select specific CSV/object columns")
    println("  --head <N> / --tail <N>                 Take first/last N rows")
    println("  --by <col> / --desc / --numeric         Sort options")
    println("  --on <col>                              Join key column")
    println("  -q, --query <expr> / --raw              Query expression & raw string output")
    println("  -o, --out <path> / --in-place / --check Output path, overwrite, or CI check")
    println("  --json / --quiet / --help / --version   Reporting & info flags")

fn str_lower_ascii(s: string) -> string:
    mut sb := strbuf_new(len(s) + 1)
    p := str_cstr(s)
    mut i := 0
    while i < len(s):
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c >= 65 and c <= 90:
            strbuf_push_char(&sb, c + 32)
        else:
            strbuf_push_char(&sb, c)
        i += 1
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn ends_with_ci(s: string, suf: string) -> int:
    ls := str_lower_ascii(s)
    if len(ls) < len(suf): return 0
    off := len(ls) - len(suf)
    mut i := 0
    while i < len(suf):
        if (ptr_read_u8(ptr_add(str_cstr(ls), off + i)) & 255) != (ptr_read_u8(ptr_add(str_cstr(suf), i)) & 255):
            return 0
        i += 1
    return 1

fn detect_fmt(path: string, text: string, forced: string) -> string:
    if forced != "auto":
        return forced
    if ends_with_ci(path, ".cl") != 0 or ends_with_ci(path, ".zk") != 0:
        return "cl"
    if ends_with_ci(path, ".json") != 0 or ends_with_ci(path, ".json5") != 0 or ends_with_ci(path, ".geojson") != 0 or ends_with_ci(path, ".ndjson") != 0:
        return "json"
    if ends_with_ci(path, ".csv") != 0 or ends_with_ci(path, ".tsv") != 0:
        return "csv"
    if ends_with_ci(path, ".yaml") != 0 or ends_with_ci(path, ".yml") != 0:
        return "yaml"
    if ends_with_ci(path, ".cld") != 0:
        return "cld"
    p := str_cstr(text)
    n := len(text)
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c != 32 and c != 9 and c != 10 and c != 13:
            if c == 123 or c == 91: return "json"
            break
        i += 1
    return "cld"

fn parse_doc_auto(path: string, opt: FmtOptions) -> JDoc:
    if path_exists(path) == 0:
        return jdoc_err("file not found: " + path, 0, 0)
    text := read_text(path)
    fmt := detect_fmt(path, text, opt.from_fmt)
    mut delim := opt.delim
    if ends_with_ci(path, ".tsv") != 0 and opt.delim == 44:
        delim = 9
    if fmt == "json":
        return json_parse(text, opt.lenient)
    if fmt == "csv":
        return csv_parse(text, delim, opt.has_header, opt.raw_strings)
    if fmt == "yaml":
        return yaml_parse(text)
    if fmt == "cld":
        return cld_parse(text)
    return jdoc_err("unsupported input format: " + fmt, 0, 0)

fn format_doc_to(d: JDoc, nid: int, to_fmt: string, opt: FmtOptions) -> string:
    if to_fmt == "csv":
        return csv_stringify(d, nid, opt.delim)
    if to_fmt == "cld":
        return cld_stringify(d, nid)
    if to_fmt == "yaml":
        return yaml_stringify(d, nid)
    if to_fmt == "ndjson":
        return json_stringify_ndjson(d, opt.sort_keys)
    ind := if opt.minify != 0: 0 else: opt.indent
    mut out := json_stringify(d, nid, ind, opt.sort_keys)
    out = out + "\n"
    return out

fn fmt_read_line() -> string:
    one := mem_alloc(2)
    mut out := ""
    mut done := 0
    while done == 0:
        n := sys_posix_read(0, one, 1)
        if n <= 0:
            done = 1
        else:
            b := ptr_read_u8(one) & 255
            if b == 10:
                done = 1
            elif b != 13:
                out = out + chr(b)
    mem_free(one)
    return out

fn run_interactive_wizard() -> FmtOptions:
    mut opt := default_options()
    println("=== cluster-fmt Interactive Wizard ===")
    print("Input file path (.json, .csv, .yaml, .cld, .cl): ")
    opt.input_path = fmt_read_line()
    if opt.input_path == "":
        opt.err = "no input file provided"
        return opt
    print("Action [format / validate / query / summary / stats] (default format): ")
    act := fmt_read_line()
    if act != "":
        opt.mode = act
    if opt.mode == "query":
        print("Query expression (e.g. .users | map(.name)): ")
        opt.query_expr = fmt_read_line()
    elif opt.mode == "format":
        print("Target format [same / json / csv / yaml / cld / ndjson] (default same): ")
        tf := fmt_read_line()
        if tf != "":
            opt.to_fmt = tf
        print("Minify output? [y/N]: ")
        mf := fmt_read_line()
        if mf == "y" or mf == "Y":
            opt.minify = 1
    print("Output file path (leave empty for stdout): ")
    opt.out_path = fmt_read_line()
    return opt

fn parse_cli_options() -> FmtOptions:
    mut opt := default_options()
    argc := sys_argc()
    mut pos_args := vector[string]()
    mut i := 0
    while i < argc:
        a := sys_arg(i)
        if a == "--help" or a == "-h":
            opt.show_help = 1
            return opt
        elif a == "--version" or a == "-v":
            opt.show_version = 1
            return opt
        elif a == "-f" or a == "--to":
            i += 1
            if i >= argc:
                opt.err = "missing value for --to"
                return opt
            opt.to_fmt = sys_arg(i)
        elif a == "--from":
            i += 1
            if i >= argc:
                opt.err = "missing value for --from"
                return opt
            opt.from_fmt = sys_arg(i)
        elif a == "-i" or a == "--indent":
            i += 1
            if i >= argc:
                opt.err = "missing value for --indent"
                return opt
            opt.indent = q_parse_int(sys_arg(i))
            opt.indent_set = 1
        elif a == "-m" or a == "--minify":
            opt.minify = 1
        elif a == "--sort-keys":
            opt.sort_keys = 1
        elif a == "--lenient":
            opt.lenient = 1
        elif a == "-d" or a == "--delimiter":
            i += 1
            if i >= argc:
                opt.err = "missing value for --delimiter"
                return opt
            dv := sys_arg(i)
            if dv == "tab" or dv == "\\t":
                opt.delim = 9
            elif len(dv) > 0:
                opt.delim = ptr_read_u8(str_cstr(dv)) & 255
        elif a == "--no-header":
            opt.has_header = 0
        elif a == "--raw-strings":
            opt.raw_strings = 1
        elif a == "--raw":
            opt.raw_out = 1
        elif a == "--cols":
            i += 1
            if i >= argc:
                opt.err = "missing value for --cols"
                return opt
            opt.cols_list = sys_arg(i)
        elif a == "--by":
            i += 1
            if i >= argc:
                opt.err = "missing value for --by"
                return opt
            opt.by_col = sys_arg(i)
        elif a == "--on":
            i += 1
            if i >= argc:
                opt.err = "missing value for --on"
                return opt
            opt.on_col = sys_arg(i)
        elif a == "--desc":
            opt.desc_sort = 1
        elif a == "--numeric":
            opt.num_sort = 1
        elif a == "--head":
            i += 1
            if i >= argc:
                opt.err = "missing value for --head"
                return opt
            opt.head_n = q_parse_int(sys_arg(i))
        elif a == "--tail":
            i += 1
            if i >= argc:
                opt.err = "missing value for --tail"
                return opt
            opt.tail_n = q_parse_int(sys_arg(i))
        elif a == "-q" or a == "--query":
            i += 1
            if i >= argc:
                opt.err = "missing value for --query"
                return opt
            opt.query_expr = sys_arg(i)
            opt.mode = "query"
        elif a == "-o" or a == "--out":
            i += 1
            if i >= argc:
                opt.err = "missing value for --out"
                return opt
            opt.out_path = sys_arg(i)
        elif a == "--in-place":
            opt.in_place = 1
        elif a == "--check":
            opt.check_only = 1
        elif a == "--json":
            opt.json_out = 1
        elif a == "--quiet":
            opt.quiet = 1
        else:
            pos_args.push(a)
        i += 1

    if pos_args.len() == 0:
        opt.err = "no input file specified"
        return opt

    first := pos_args[0]
    if first == "validate" or first == "query" or first == "diff" or first == "stats" or first == "summary" or first == "freq" or first == "sort" or first == "join" or first == "stream":
        opt.mode = first
        if pos_args.len() < 2:
            opt.err = "missing file argument for '" + first + "'"
            return opt
        opt.input_path = pos_args[1]
        if first == "query":
            if pos_args.len() >= 3:
                opt.query_expr = pos_args[2]
            elif opt.query_expr == "":
                opt.err = "missing query expression"
                return opt
        elif first == "stream":
            if pos_args.len() >= 3:
                opt.query_expr = pos_args[2]
            else:
                opt.query_expr = "."
        elif first == "freq":
            if pos_args.len() < 3:
                opt.err = "freq requires a column name: cluster-fmt freq <file> <col>"
                return opt
            opt.by_col = pos_args[2]
        elif first == "diff" or first == "join":
            if pos_args.len() < 3:
                opt.err = first + " requires two files"
                return opt
            opt.input_path2 = pos_args[2]
    else:
        opt.input_path = first
    return opt

fn emit_output(content: string, out_path: string) -> int:
    if out_path != "":
        ok := write_text(out_path, content)
        if ok == 0:
            println("Error: failed to write " + out_path)
            return 1
        return 0
    print(content)
    return 0

fn run_stream_ndjson(path: string, opt: FmtOptions) -> int:
    if path_exists(path) == 0:
        println("Error: file not found: " + path)
        return 1
    fd := sys_posix_open_ro(path)
    if fd < 0:
        println("Error: cannot open " + path)
        return 1

    buf_sz := 65536
    buf := mem_alloc(buf_sz)
    mut line_sb := strbuf_new(512)
    mut out_sb := strbuf_new(1024)
    mut count := 0
    mut line_no := 0

    while true:
        nr := sys_posix_read(fd, buf, buf_sz)
        if nr <= 0: break
        mut i := 0
        while i < nr:
            c := ptr_read_u8(ptr_add(buf, i)) & 255
            if c == 10:
                line_no += 1
                ln := q_trim(strbuf_finish(&line_sb))
                strbuf_clear(&line_sb)
                if ln != "":
                    mut ld := json_parse(ln, opt.lenient)
                    if ld.ok == 0:
                        println("Stream error line " + str(line_no) + ": " + ld.err)
                        mem_free(buf)
                        strbuf_free(&line_sb)
                        strbuf_free(&out_sb)
                        _c1 := sys_posix_close(fd)
                        return 1
                    qr := q_eval(&ld, opt.query_expr)
                    if qr.ok == 0:
                        println("Query error: " + qr.err)
                        mem_free(buf)
                        strbuf_free(&line_sb)
                        strbuf_free(&out_sb)
                        _c2 := sys_posix_close(fd)
                        return 1
                    mut k := 0
                    while k < qr.ids.len():
                        nid := qr.ids[k]
                        node := ld.nodes[nid]
                        if opt.raw_out != 0 and node.kind == 3:
                            strbuf_push(&out_sb, node.sval)
                        else:
                            strbuf_push(&out_sb, json_stringify(ld, nid, 0, opt.sort_keys))
                        strbuf_push_char(&out_sb, 10)
                        count += 1
                        k += 1
            elif c != 13:
                strbuf_push_char(&line_sb, c)
            i += 1
        if opt.head_n > 0 and count >= opt.head_n:
            break

    // Flush trailing line if no final newline
    rem := q_trim(strbuf_finish(&line_sb))
    if rem != "" and (opt.head_n <= 0 or count < opt.head_n):
        mut ld := json_parse(rem, opt.lenient)
        if ld.ok != 0:
            qr := q_eval(&ld, opt.query_expr)
            if qr.ok != 0:
                mut k := 0
                while k < qr.ids.len():
                    nid := qr.ids[k]
                    node := ld.nodes[nid]
                    if opt.raw_out != 0 and node.kind == 3:
                        strbuf_push(&out_sb, node.sval)
                    else:
                        strbuf_push(&out_sb, json_stringify(ld, nid, 0, opt.sort_keys))
                    strbuf_push_char(&out_sb, 10)
                    k += 1

    _c3 := sys_posix_close(fd)
    mem_free(buf)
    strbuf_free(&line_sb)
    res := strbuf_finish(&out_sb)
    strbuf_free(&out_sb)
    return emit_output(res, opt.out_path)

fn main() -> int:
    mut opt := default_options()
    if sys_argc() == 0:
        opt = run_interactive_wizard()
    else:
        opt = parse_cli_options()

    if opt.show_help != 0:
        print_usage()
        return 0
    if opt.show_version != 0:
        println("cluster-fmt 2.0.0 (pure Cluster)")
        return 0
    if opt.err != "":
        println("Error: " + opt.err)
        return 1

    if opt.mode == "stream":
        return run_stream_ndjson(opt.input_path, opt)

    if opt.mode == "diff":
        da := parse_doc_auto(opt.input_path, opt)
        if da.ok == 0:
            println("Error in " + opt.input_path + " (line " + str(da.err_line) + ", col " + str(da.err_col) + "): " + da.err)
            return 1
        db := parse_doc_auto(opt.input_path2, opt)
        if db.ok == 0:
            println("Error in " + opt.input_path2 + " (line " + str(db.err_line) + ", col " + str(db.err_col) + "): " + db.err)
            return 1
        mut diffs := vector[string]()
        diff_walk(da, da.root, db, db.root, "$", &diffs)
        if diffs.len() == 0:
            if opt.quiet == 0: println("No differences.")
            return 0
        mut sb := strbuf_new(256)
        mut i := 0
        while i < diffs.len():
            strbuf_push(&sb, diffs[i])
            strbuf_push_char(&sb, 10)
            i += 1
        res := strbuf_finish(&sb)
        strbuf_free(&sb)
        rc_diff := emit_output(res, opt.out_path)
        if rc_diff != 0: return rc_diff
        return 1

    if opt.mode == "join":
        if opt.on_col == "":
            println("Error: join requires --on <column>")
            return 1
        da := parse_doc_auto(opt.input_path, opt)
        if da.ok == 0:
            println("Error in " + opt.input_path + ": " + da.err)
            return 1
        db := parse_doc_auto(opt.input_path2, opt)
        if db.ok == 0:
            println("Error in " + opt.input_path2 + ": " + db.err)
            return 1
        mut joined := tab_join(da, db, opt.on_col)
        if joined.ok == 0:
            println("Error: " + joined.err)
            return 1
        if opt.cols_list != "":
            tab_select_cols(&joined, opt.cols_list)
        if opt.head_n > 0 or opt.tail_n > 0:
            tab_slice_rows(&joined, opt.head_n, opt.tail_n)
        in_fmt := detect_fmt(opt.input_path, "", opt.from_fmt)
        target := if opt.to_fmt == "same": in_fmt else: opt.to_fmt
        return emit_output(format_doc_to(joined, joined.root, target, opt), opt.out_path)

    // Cluster source code formatting mode (.cl / .zk)
    if opt.mode == "format":
        if path_exists(opt.input_path) == 0:
            println("Invalid " + opt.input_path + " (line 0, col 0): file not found: " + opt.input_path)
            return 1
        orig_raw := read_text(opt.input_path)
        in_fmt := detect_fmt(opt.input_path, orig_raw, opt.from_fmt)
        if in_fmt == "cl":
            step := if opt.indent_set != 0: opt.indent else: 4
            formatted_cl := format_cluster_source(orig_raw, step)
            if opt.check_only != 0:
                if orig_raw != formatted_cl:
                    if opt.quiet == 0: println("[UNFORMATTED] " + opt.input_path)
                    return 1
                if opt.quiet == 0: println("[OK] " + opt.input_path + " is formatted")
                return 0
            dest := if opt.in_place != 0: opt.input_path else: opt.out_path
            return emit_output(formatted_cl, dest)

    mut doc := parse_doc_auto(opt.input_path, opt)
    if doc.ok == 0:
        println("Invalid " + opt.input_path + " (line " + str(doc.err_line) + ", col " + str(doc.err_col) + "): " + doc.err)
        return 1

    if opt.cols_list != "":
        tab_select_cols(&doc, opt.cols_list)
    if opt.head_n > 0 or opt.tail_n > 0:
        tab_slice_rows(&doc, opt.head_n, opt.tail_n)

    if opt.mode == "validate":
        if opt.quiet == 0:
            println("[OK] " + opt.input_path + " is valid (" + str(doc.nodes.len()) + " nodes)")
        return 0

    if opt.mode == "summary":
        return emit_output(tab_summary(doc), opt.out_path)

    if opt.mode == "freq":
        return emit_output(tab_freq(doc, opt.by_col), opt.out_path)

    if opt.mode == "sort":
        if opt.by_col == "":
            println("Error: sort requires --by <column>")
            return 1
        tab_sort(&doc, opt.by_col, opt.desc_sort, opt.num_sort)
        in_fmt := detect_fmt(opt.input_path, "", opt.from_fmt)
        target := if opt.to_fmt == "same": in_fmt else: opt.to_fmt
        dest := if opt.in_place != 0: opt.input_path else: opt.out_path
        return emit_output(format_doc_to(doc, doc.root, target, opt), dest)

    if opt.mode == "stats":
        mut st := DocStats(total_nodes: 0, objects: 0, arrays: 0, strings: 0, numbers: 0, bools: 0, nulls: 0, total_keys: 0, max_depth: 0)
        stats_walk(doc, doc.root, 1, &st)
        if opt.json_out != 0:
            s := "{\"path\":\"" + opt.input_path + "\"" +
                 ",\"total_nodes\":" + str(st.total_nodes) +
                 ",\"objects\":" + str(st.objects) +
                 ",\"arrays\":" + str(st.arrays) +
                 ",\"strings\":" + str(st.strings) +
                 ",\"numbers\":" + str(st.numbers) +
                 ",\"booleans\":" + str(st.bools) +
                 ",\"nulls\":" + str(st.nulls) +
                 ",\"total_keys\":" + str(st.total_keys) +
                 ",\"max_depth\":" + str(st.max_depth) + "}\n"
            return emit_output(s, opt.out_path)
        println("File:        " + opt.input_path)
        println("Total nodes: " + str(st.total_nodes))
        println("Objects:     " + str(st.objects) + " (" + str(st.total_keys) + " total keys)")
        println("Arrays:      " + str(st.arrays))
        println("Strings:     " + str(st.strings))
        println("Numbers:     " + str(st.numbers))
        println("Booleans:    " + str(st.bools))
        println("Nulls:       " + str(st.nulls))
        println("Max depth:   " + str(st.max_depth))
        return 0

    if opt.mode == "query":
        qr := q_eval(&doc, opt.query_expr)
        if qr.ok == 0:
            println("Query error: " + qr.err)
            return 1
        mut sb := strbuf_new(256)
        mut i := 0
        ind := if opt.minify != 0: 0 else: opt.indent
        while i < qr.ids.len():
            nid := qr.ids[i]
            node := doc.nodes[nid]
            if opt.raw_out != 0 and node.kind == 3:
                strbuf_push(&sb, node.sval)
            else:
                strbuf_push(&sb, json_stringify(doc, nid, ind, opt.sort_keys))
            strbuf_push_char(&sb, 10)
            i += 1
        res := strbuf_finish(&sb)
        strbuf_free(&sb)
        return emit_output(res, opt.out_path)

    // format / convert mode
    orig := read_text(opt.input_path)
    in_fmt := detect_fmt(opt.input_path, orig, opt.from_fmt)
    target := if opt.to_fmt == "same": in_fmt else: opt.to_fmt
    formatted := format_doc_to(doc, doc.root, target, opt)

    if opt.check_only != 0:
        if orig != formatted:
            if opt.quiet == 0: println("[UNFORMATTED] " + opt.input_path)
            return 1
        if opt.quiet == 0: println("[OK] " + opt.input_path + " is formatted")
        return 0

    dest := if opt.in_place != 0: opt.input_path else: opt.out_path
    return emit_output(formatted, dest)
