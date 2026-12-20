// .cld (Cluster Document) parser and serializer
import std.strbuf

struct CldParser:
    p: ptr
    len: int
    pos: int
    line: int
    col: int
    err: string
    err_line: int
    err_col: int

fn cp_peek(cp: CldParser) -> int:
    if cp.pos >= cp.len: return -1
    return ptr_read_u8(ptr_add(cp.p, cp.pos)) & 255

fn cp_peek_at(cp: CldParser, off: int) -> int:
    idx := cp.pos + off
    if idx < 0 or idx >= cp.len: return -1
    return ptr_read_u8(ptr_add(cp.p, idx)) & 255

fn cp_adv(&cp: CldParser) -> int:
    if cp.pos >= cp.len: return -1
    c := ptr_read_u8(ptr_add(cp.p, cp.pos)) & 255
    cp.pos += 1
    if c == 10:
        cp.line += 1
        cp.col = 1
    else:
        cp.col += 1
    return c

fn cp_skip_ws(&cp: CldParser):
    while cp.pos < cp.len:
        c := cp_peek(cp)
        if c == 32 or c == 9 or c == 10 or c == 13:
            cp_adv(&cp)
        elif c == 35: // # comment
            while cp.pos < cp.len and cp_peek(cp) != 10:
                cp_adv(&cp)
        elif c == 47 and cp_peek_at(cp, 1) == 47: // // comment
            while cp.pos < cp.len and cp_peek(cp) != 10:
                cp_adv(&cp)
        else:
            break

fn cp_parse_quoted(&cp: CldParser, qch: int) -> string:
    cp_adv(&cp)
    mut sb := strbuf_new(32)
    while cp.pos < cp.len:
        c := cp_adv(&cp)
        if c == qch:
            res := strbuf_finish(&sb)
            strbuf_free(&sb)
            return res
        if c == 92:
            e := cp_adv(&cp)
            if e == 110: strbuf_push_char(&sb, 10)
            elif e == 114: strbuf_push_char(&sb, 13)
            elif e == 116: strbuf_push_char(&sb, 9)
            elif e >= 0: strbuf_push_char(&sb, e)
        else:
            strbuf_push_char(&sb, c)
    strbuf_free(&sb)
    cp.err = "unterminated quoted string in .cld"
    cp.err_line = cp.line
    cp.err_col = cp.col
    return ""

fn cp_parse_bare_token(&cp: CldParser) -> string:
    mut sb := strbuf_new(32)
    while cp.pos < cp.len:
        c := cp_peek(cp)
        if c == 32 or c == 9 or c == 10 or c == 13 or c == 44 or c == 58 or c == 61 or c == 123 or c == 125 or c == 91 or c == 93 or c == 35:
            break
        strbuf_push_char(&sb, c)
        cp_adv(&cp)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn cp_scalar_node(&d: JDoc, s: string) -> int:
    if s == "true": return jdoc_add_bool(&d, 1)
    if s == "false": return jdoc_add_bool(&d, 0)
    if s == "null": return jdoc_add_null(&d)
    if csv_is_num_lex(s) != 0: return jdoc_add_num(&d, s)
    return jdoc_add_str(&d, s)

fn cp_parse_value(&cp: CldParser, &d: JDoc) -> int:
    cp_skip_ws(&cp)
    c := cp_peek(cp)
    if c < 0:
        cp.err = "unexpected end of .cld input"
        cp.err_line = cp.line
        cp.err_col = cp.col
        return -1
    if c == 34 or c == 39:
        s := cp_parse_quoted(&cp, c)
        if cp.err != "": return -1
        return jdoc_add_str(&d, s)
    if c == 91: // [
        cp_adv(&cp)
        arr_id := jdoc_add_arr(&d)
        while true:
            cp_skip_ws(&cp)
            if cp_peek(cp) == 93:
                cp_adv(&cp)
                return arr_id
            vid := cp_parse_value(&cp, &d)
            if vid < 0: return -1
            jdoc_arr_push(&d, arr_id, vid)
            cp_skip_ws(&cp)
            if cp_peek(cp) == 44:
                cp_adv(&cp)
            elif cp_peek(cp) == 93:
                cp_adv(&cp)
                return arr_id
    if c == 123: // {
        cp_adv(&cp)
        obj_id := jdoc_add_obj(&d)
        while true:
            cp_skip_ws(&cp)
            nc := cp_peek(cp)
            if nc == 125:
                cp_adv(&cp)
                return obj_id
            if nc < 0:
                cp.err = "unterminated '{' block in .cld"
                cp.err_line = cp.line
                cp.err_col = cp.col
                return -1
            mut k := ""
            if nc == 34 or nc == 39:
                k = cp_parse_quoted(&cp, nc)
            else:
                k = cp_parse_bare_token(&cp)
            if cp.err != "": return -1
            cp_skip_ws(&cp)
            sep := cp_peek(cp)
            if sep == 58 or sep == 61: // : or =
                cp_adv(&cp)
            vid := cp_parse_value(&cp, &d)
            if vid < 0: return -1
            jdoc_obj_set(&d, obj_id, k, vid)
            cp_skip_ws(&cp)
            if cp_peek(cp) == 44 or cp_peek(cp) == 59:
                cp_adv(&cp)
    // Bare value (possibly up to end of line if unquoted phrase)
    tok := cp_parse_bare_token(&cp)
    return cp_scalar_node(&d, tok)

fn cld_parse(text: string) -> JDoc:
    mut d := jdoc_new()
    mut cp := CldParser(
        p: str_cstr(text), len: len(text), pos: 0, line: 1, col: 1,
        err: "", err_line: 0, err_col: 0
    )
    cp_skip_ws(&cp)
    c := cp_peek(cp)
    if c == 123 or c == 91:
        r := cp_parse_value(&cp, &d)
        if r < 0: return jdoc_err(cp.err, cp.err_line, cp.err_col)
        d.root = r
        return d

    // Top-level key-value / block pairs
    obj_id := jdoc_add_obj(&d)
    while true:
        cp_skip_ws(&cp)
        nc := cp_peek(cp)
        if nc < 0: break
        mut k := ""
        if nc == 34 or nc == 39:
            k = cp_parse_quoted(&cp, nc)
        else:
            k = cp_parse_bare_token(&cp)
        if cp.err != "": return jdoc_err(cp.err, cp.err_line, cp.err_col)
        if k == "":
            return jdoc_err("expected key in .cld document", cp.line, cp.col)
        cp_skip_ws(&cp)
        sep := cp_peek(cp)
        if sep == 58 or sep == 61:
            cp_adv(&cp)
        vid := cp_parse_value(&cp, &d)
        if vid < 0: return jdoc_err(cp.err, cp.err_line, cp.err_col)
        jdoc_obj_set(&d, obj_id, k, vid)
        cp_skip_ws(&cp)
        if cp_peek(cp) == 44 or cp_peek(cp) == 59:
            cp_adv(&cp)
    d.root = obj_id
    return d

fn cld_is_bare_safe(s: string) -> int:
    n := len(s)
    if n == 0: return 0
    if s == "true" or s == "false" or s == "null": return 0
    p := str_cstr(s)
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        ok := (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or (c >= 48 and c <= 57) or c == 95 or c == 45 or c == 46
        if ok == 0: return 0
        i += 1
    return 1

fn cld_write_node(d: JDoc, nid: int, &sb: StrBuf, depth: int):
    node := d.nodes[nid]
    k := node.kind
    if k == 0 or k == 1 or k == 2:
        strbuf_push(&sb, node.sval)
    elif k == 3:
        if cld_is_bare_safe(node.sval) != 0 and csv_is_num_lex(node.sval) == 0:
            strbuf_push(&sb, node.sval)
        else:
            json_push_escaped(&sb, node.sval)
    elif k == 4:
        n := node.vals.len()
        if n == 0:
            strbuf_push(&sb, "[]")
            return
        strbuf_push_char(&sb, 91)
        mut i := 0
        while i < n:
            if i > 0: strbuf_push(&sb, ", ")
            cld_write_node(d, node.vals[i], &sb, depth + 1)
            i += 1
        strbuf_push_char(&sb, 93)
    elif k == 5:
        n := node.keys.len()
        if n == 0:
            strbuf_push(&sb, "{}")
            return
        strbuf_push_char(&sb, 123)
        strbuf_push_char(&sb, 10)
        mut i := 0
        while i < n:
            json_push_indent(&sb, depth + 1, 2)
            key := node.keys[i]
            if cld_is_bare_safe(key) != 0:
                strbuf_push(&sb, key)
            else:
                json_push_escaped(&sb, key)
            child := d.nodes[node.vals[i]]
            if child.kind == 5:
                strbuf_push_char(&sb, 32)
            else:
                strbuf_push(&sb, ": ")
            cld_write_node(d, node.vals[i], &sb, depth + 1)
            strbuf_push_char(&sb, 10)
            i += 1
        json_push_indent(&sb, depth, 2)
        strbuf_push_char(&sb, 125)

fn cld_stringify(d: JDoc, nid: int) -> string:
    mut sb := strbuf_new(512)
    root := d.nodes[nid]
    if root.kind == 5:
        mut i := 0
        n := root.keys.len()
        while i < n:
            key := root.keys[i]
            if cld_is_bare_safe(key) != 0:
                strbuf_push(&sb, key)
            else:
                json_push_escaped(&sb, key)
            child := d.nodes[root.vals[i]]
            if child.kind == 5:
                strbuf_push_char(&sb, 32)
            else:
                strbuf_push(&sb, ": ")
            cld_write_node(d, root.vals[i], &sb, 0)
            strbuf_push_char(&sb, 10)
            i += 1
    else:
        cld_write_node(d, nid, &sb, 0)
        strbuf_push_char(&sb, 10)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res
