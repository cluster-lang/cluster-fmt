// RFC 8259 JSON parser (with optional lenient mode) and fast StrBuf serializer
import std.strbuf

struct JParser:
    p: ptr
    len: int
    pos: int
    line: int
    col: int
    lenient: int
    err: string
    err_line: int
    err_col: int

fn jp_peek(jp: JParser) -> int:
    if jp.pos >= jp.len:
        return -1
    return ptr_read_u8(ptr_add(jp.p, jp.pos)) & 255

fn jp_peek_at(jp: JParser, off: int) -> int:
    idx := jp.pos + off
    if idx < 0 or idx >= jp.len:
        return -1
    return ptr_read_u8(ptr_add(jp.p, idx)) & 255

fn jp_adv(&jp: JParser) -> int:
    if jp.pos >= jp.len:
        return -1
    c := ptr_read_u8(ptr_add(jp.p, jp.pos)) & 255
    jp.pos += 1
    if c == 10:
        jp.line += 1
        jp.col = 1
    else:
        jp.col += 1
    return c

fn jp_fail(&jp: JParser, msg: string) -> int:
    if jp.err == "":
        jp.err = msg
        jp.err_line = jp.line
        jp.err_col = jp.col
    return -1

fn jp_skip_ws(&jp: JParser):
    while jp.pos < jp.len:
        c := jp_peek(jp)
        if c == 32 or c == 9 or c == 10 or c == 13:
            jp_adv(&jp)
        elif jp.lenient != 0 and c == 47:
            c1 := jp_peek_at(jp, 1)
            if c1 == 47: // // line comment
                jp_adv(&jp)
                jp_adv(&jp)
                while jp.pos < jp.len and jp_peek(jp) != 10:
                    jp_adv(&jp)
            elif c1 == 42: // /* block comment */
                jp_adv(&jp)
                jp_adv(&jp)
                while jp.pos < jp.len:
                    if jp_peek(jp) == 42 and jp_peek_at(jp, 1) == 47:
                        jp_adv(&jp)
                        jp_adv(&jp)
                        break
                    jp_adv(&jp)
            else:
                break
        else:
            break

fn jp_hex_val(c: int) -> int:
    if c >= 48 and c <= 57: return c - 48
    if c >= 65 and c <= 70: return c - 55
    if c >= 97 and c <= 102: return c - 87
    return -1

fn jp_push_utf8(&sb: StrBuf, cp: int):
    if cp <= 127:
        strbuf_push_char(&sb, cp)
    elif cp <= 2047:
        strbuf_push_char(&sb, 192 | (cp >> 6))
        strbuf_push_char(&sb, 128 | (cp & 63))
    elif cp <= 65535:
        strbuf_push_char(&sb, 224 | (cp >> 12))
        strbuf_push_char(&sb, 128 | ((cp >> 6) & 63))
        strbuf_push_char(&sb, 128 | (cp & 63))
    else:
        strbuf_push_char(&sb, 240 | (cp >> 18))
        strbuf_push_char(&sb, 128 | ((cp >> 12) & 63))
        strbuf_push_char(&sb, 128 | ((cp >> 6) & 63))
        strbuf_push_char(&sb, 128 | (cp & 63))

fn jp_parse_hex4(&jp: JParser) -> int:
    mut v := 0
    mut i := 0
    while i < 4:
        c := jp_adv(&jp)
        h := jp_hex_val(c)
        if h < 0:
            jp_fail(&jp, "invalid \\uXXXX escape")
            return -1
        v = (v << 4) | h
        i += 1
    return v

fn jp_parse_string_raw(&jp: JParser) -> string:
    if jp_adv(&jp) != 34:
        jp_fail(&jp, "expected '\"'")
        return ""
    mut sb := strbuf_new(64)
    while jp.pos < jp.len:
        c := jp_adv(&jp)
        if c == 34:
            res := strbuf_finish(&sb)
            strbuf_free(&sb)
            return res
        if c < 32:
            strbuf_free(&sb)
            jp_fail(&jp, "unescaped control character in string")
            return ""
        if c == 92:
            esc := jp_adv(&jp)
            if esc < 0:
                strbuf_free(&sb)
                jp_fail(&jp, "unterminated escape in string")
                return ""
            if esc == 34: strbuf_push_char(&sb, 34)
            elif esc == 92: strbuf_push_char(&sb, 92)
            elif esc == 47: strbuf_push_char(&sb, 47)
            elif esc == 98: strbuf_push_char(&sb, 8)
            elif esc == 102: strbuf_push_char(&sb, 12)
            elif esc == 110: strbuf_push_char(&sb, 10)
            elif esc == 114: strbuf_push_char(&sb, 13)
            elif esc == 116: strbuf_push_char(&sb, 9)
            elif esc == 117:
                cp := jp_parse_hex4(&jp)
                if cp < 0:
                    strbuf_free(&sb)
                    return ""
                if cp >= 55296 and cp <= 56319:
                    if jp_peek(jp) == 92 and jp_peek_at(jp, 1) == 117:
                        jp_adv(&jp)
                        jp_adv(&jp)
                        lo := jp_parse_hex4(&jp)
                        if lo < 0:
                            strbuf_free(&sb)
                            return ""
                        if lo >= 56320 and lo <= 57343:
                            full := 65536 + (((cp - 55296) << 10) | (lo - 56320))
                            jp_push_utf8(&sb, full)
                        else:
                            jp_push_utf8(&sb, cp)
                            jp_push_utf8(&sb, lo)
                    else:
                        jp_push_utf8(&sb, cp)
                else:
                    jp_push_utf8(&sb, cp)
            else:
                strbuf_free(&sb)
                jp_fail(&jp, "invalid escape sequence")
                return ""
        else:
            strbuf_push_char(&sb, c)
    strbuf_free(&sb)
    jp_fail(&jp, "unterminated string literal")
    return ""

fn jp_parse_number(&jp: JParser, &d: JDoc) -> int:
    start := jp.pos
    if jp_peek(jp) == 45:
        jp_adv(&jp)
    c0 := jp_peek(jp)
    if c0 == 48:
        jp_adv(&jp)
    elif c0 >= 49 and c0 <= 57:
        jp_adv(&jp)
        while jp_peek(jp) >= 48 and jp_peek(jp) <= 57:
            jp_adv(&jp)
    else:
        return jp_fail(&jp, "invalid number")

    if jp_peek(jp) == 46:
        jp_adv(&jp)
        if jp_peek(jp) < 48 or jp_peek(jp) > 57:
            return jp_fail(&jp, "expected digit after decimal point")
        while jp_peek(jp) >= 48 and jp_peek(jp) <= 57:
            jp_adv(&jp)

    ec := jp_peek(jp)
    if ec == 101 or ec == 69:
        jp_adv(&jp)
        sc := jp_peek(jp)
        if sc == 43 or sc == 45:
            jp_adv(&jp)
        if jp_peek(jp) < 48 or jp_peek(jp) > 57:
            return jp_fail(&jp, "expected digit in exponent")
        while jp_peek(jp) >= 48 and jp_peek(jp) <= 57:
            jp_adv(&jp)

    mut sb := strbuf_new(jp.pos - start + 1)
    strbuf_push_bytes(&sb, ptr_add(jp.p, start), jp.pos - start)
    lex := strbuf_finish(&sb)
    strbuf_free(&sb)
    return jdoc_add_num(&d, lex)

fn jp_parse_value(&jp: JParser, &d: JDoc) -> int:
    jp_skip_ws(&jp)
    c := jp_peek(jp)
    if c < 0:
        return jp_fail(&jp, "unexpected end of input")
    if c == 34:
        s := jp_parse_string_raw(&jp)
        if jp.err != "": return -1
        return jdoc_add_str(&d, s)
    if c == 123: // {
        jp_adv(&jp)
        obj_id := jdoc_add_obj(&d)
        jp_skip_ws(&jp)
        if jp_peek(jp) == 125:
            jp_adv(&jp)
            return obj_id
        while true:
            jp_skip_ws(&jp)
            if jp.lenient != 0 and jp_peek(jp) == 125:
                jp_adv(&jp)
                return obj_id
            if jp_peek(jp) != 34:
                return jp_fail(&jp, "expected object key string")
            k := jp_parse_string_raw(&jp)
            if jp.err != "": return -1
            jp_skip_ws(&jp)
            if jp_adv(&jp) != 58:
                return jp_fail(&jp, "expected ':' after object key")
            vid := jp_parse_value(&jp, &d)
            if vid < 0: return -1
            jdoc_obj_set(&d, obj_id, k, vid)
            jp_skip_ws(&jp)
            nc := jp_peek(jp)
            if nc == 44:
                jp_adv(&jp)
            elif nc == 125:
                jp_adv(&jp)
                return obj_id
            else:
                return jp_fail(&jp, "expected ',' or '}' in object")
    if c == 91: // [
        jp_adv(&jp)
        arr_id := jdoc_add_arr(&d)
        jp_skip_ws(&jp)
        if jp_peek(jp) == 93:
            jp_adv(&jp)
            return arr_id
        while true:
            jp_skip_ws(&jp)
            if jp.lenient != 0 and jp_peek(jp) == 93:
                jp_adv(&jp)
                return arr_id
            cid := jp_parse_value(&jp, &d)
            if cid < 0: return -1
            jdoc_arr_push(&d, arr_id, cid)
            jp_skip_ws(&jp)
            nc := jp_peek(jp)
            if nc == 44:
                jp_adv(&jp)
            elif nc == 93:
                jp_adv(&jp)
                return arr_id
            else:
                return jp_fail(&jp, "expected ',' or ']' in array")
    if c == 116: // true
        if jp_peek_at(jp, 1) == 114 and jp_peek_at(jp, 2) == 117 and jp_peek_at(jp, 3) == 101:
            jp_adv(&jp); jp_adv(&jp); jp_adv(&jp); jp_adv(&jp)
            return jdoc_add_bool(&d, 1)
        return jp_fail(&jp, "invalid literal")
    if c == 102: // false
        if jp_peek_at(jp, 1) == 97 and jp_peek_at(jp, 2) == 108 and jp_peek_at(jp, 3) == 115 and jp_peek_at(jp, 4) == 101:
            jp_adv(&jp); jp_adv(&jp); jp_adv(&jp); jp_adv(&jp); jp_adv(&jp)
            return jdoc_add_bool(&d, 0)
        return jp_fail(&jp, "invalid literal")
    if c == 110: // null
        if jp_peek_at(jp, 1) == 117 and jp_peek_at(jp, 2) == 108 and jp_peek_at(jp, 3) == 108:
            jp_adv(&jp); jp_adv(&jp); jp_adv(&jp); jp_adv(&jp)
            return jdoc_add_null(&d)
        return jp_fail(&jp, "invalid literal")
    if c == 45 or (c >= 48 and c <= 57):
        return jp_parse_number(&jp, &d)
    return jp_fail(&jp, "unexpected character")

fn json_parse(text: string, lenient: int) -> JDoc:
    mut d := jdoc_new()
    mut jp := JParser(
        p: str_cstr(text), len: len(text), pos: 0, line: 1, col: 1,
        lenient: lenient, err: "", err_line: 0, err_col: 0
    )
    // Skip UTF-8 BOM if present
    if jp.len >= 3 and jp_peek_at(jp, 0) == 239 and jp_peek_at(jp, 1) == 187 and jp_peek_at(jp, 2) == 191:
        jp.pos = 3
    root := jp_parse_value(&jp, &d)
    if root < 0:
        return jdoc_err(jp.err, jp.err_line, jp.err_col)
    jp_skip_ws(&jp)
    if jp.pos < jp.len:
        return jdoc_err("unexpected trailing content", jp.line, jp.col)
    d.root = root
    return d

fn json_push_escaped(&sb: StrBuf, s: string):
    strbuf_push_char(&sb, 34)
    n := len(s)
    p := str_cstr(s)
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34: strbuf_push(&sb, "\\\"")
        elif c == 92: strbuf_push(&sb, "\\\\")
        elif c == 8: strbuf_push(&sb, "\\b")
        elif c == 12: strbuf_push(&sb, "\\f")
        elif c == 10: strbuf_push(&sb, "\\n")
        elif c == 13: strbuf_push(&sb, "\\r")
        elif c == 9: strbuf_push(&sb, "\\t")
        elif c < 32:
            hex := "0123456789abcdef"
            strbuf_push(&sb, "\\u00")
            strbuf_push_char(&sb, ptr_read_u8(ptr_add(str_cstr(hex), (c >> 4) & 15)) & 255)
            strbuf_push_char(&sb, ptr_read_u8(ptr_add(str_cstr(hex), c & 15)) & 255)
        else:
            strbuf_push_char(&sb, c)
        i += 1
    strbuf_push_char(&sb, 34)

fn json_push_indent(&sb: StrBuf, depth: int, indent: int):
    total := depth * indent
    mut i := 0
    while i < total:
        strbuf_push_char(&sb, 32)
        i += 1

fn json_write_node(d: JDoc, nid: int, &sb: StrBuf, depth: int, indent: int, sort_keys: int):
    node := d.nodes[nid]
    k := node.kind
    if k == 0:
        strbuf_push(&sb, "null")
    elif k == 1:
        strbuf_push(&sb, node.sval)
    elif k == 2:
        strbuf_push(&sb, node.sval)
    elif k == 3:
        json_push_escaped(&sb, node.sval)
    elif k == 4:
        n := node.vals.len()
        if n == 0:
            strbuf_push(&sb, "[]")
            return
        strbuf_push_char(&sb, 91)
        if indent > 0: strbuf_push_char(&sb, 10)
        mut i := 0
        while i < n:
            if indent > 0: json_push_indent(&sb, depth + 1, indent)
            json_write_node(d, node.vals[i], &sb, depth + 1, indent, sort_keys)
            if i + 1 < n: strbuf_push_char(&sb, 44)
            if indent > 0: strbuf_push_char(&sb, 10)
            i += 1
        if indent > 0: json_push_indent(&sb, depth, indent)
        strbuf_push_char(&sb, 93)
    elif k == 5:
        n := node.keys.len()
        if n == 0:
            strbuf_push(&sb, "{}")
            return
        // Build index order (optionally sorted by key)
        mut order := vector[int]()
        mut i := 0
        while i < n:
            order.push(i)
            i += 1
        if sort_keys != 0 and n > 1:
            mut a := 1
            while a < n:
                ki := order[a]
                ks := node.keys[ki]
                mut b := a - 1
                while b >= 0 and node.keys[order[b]] > ks:
                    order[b + 1] = order[b]
                    b -= 1
                order[b + 1] = ki
                a += 1

        strbuf_push_char(&sb, 123)
        if indent > 0: strbuf_push_char(&sb, 10)
        i = 0
        while i < n:
            idx := order[i]
            if indent > 0: json_push_indent(&sb, depth + 1, indent)
            json_push_escaped(&sb, node.keys[idx])
            if indent > 0:
                strbuf_push(&sb, ": ")
            else:
                strbuf_push_char(&sb, 58)
            json_write_node(d, node.vals[idx], &sb, depth + 1, indent, sort_keys)
            if i + 1 < n: strbuf_push_char(&sb, 44)
            if indent > 0: strbuf_push_char(&sb, 10)
            i += 1
        if indent > 0: json_push_indent(&sb, depth, indent)
        strbuf_push_char(&sb, 125)

fn json_stringify(d: JDoc, nid: int, indent: int, sort_keys: int) -> string:
    mut sb := strbuf_new(1024)
    json_write_node(d, nid, &sb, 0, indent, sort_keys)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn json_stringify_ndjson(d: JDoc, sort_keys: int) -> string:
    mut sb := strbuf_new(1024)
    root := d.nodes[d.root]
    if root.kind == 4:
        n := root.vals.len()
        mut i := 0
        while i < n:
            json_write_node(d, root.vals[i], &sb, 0, 0, sort_keys)
            strbuf_push_char(&sb, 10)
            i += 1
    else:
        json_write_node(d, d.root, &sb, 0, 0, sort_keys)
        strbuf_push_char(&sb, 10)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res
