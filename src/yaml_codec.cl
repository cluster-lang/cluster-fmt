// YAML parser and serializer for cluster-fmt
import std.strbuf

fn ym_rtrim(s: string) -> string:
    return cf_rtrim(s)

fn ym_parse_scalar(&d: JDoc, raw: string) -> int:
    s := q_trim(raw)
    if s == "" or s == "null" or s == "~":
        return jdoc_add_null(&d)
    if s == "true": return jdoc_add_bool(&d, 1)
    if s == "false": return jdoc_add_bool(&d, 0)
    n := len(s)
    p := str_cstr(s)
    if n >= 2:
        c0 := ptr_read_u8(p) & 255
        c1 := ptr_read_u8(ptr_add(p, n - 1)) & 255
        if (c0 == 34 and c1 == 34) or (c0 == 39 and c1 == 39):
            mut sb := strbuf_new(n)
            strbuf_push_bytes(&sb, ptr_add(p, 1), n - 2)
            res := strbuf_finish(&sb)
            strbuf_free(&sb)
            return jdoc_add_str(&d, res)
    if csv_is_num_lex(s) != 0:
        return jdoc_add_num(&d, s)
    return jdoc_add_str(&d, s)

fn ym_strip_comment(s: string) -> string:
    n := len(s)
    p := str_cstr(s)
    mut in_s := 0
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34 or c == 39: in_s = 1 - in_s
        elif in_s == 0 and c == 35 and (i == 0 or (ptr_read_u8(ptr_add(p, i - 1)) & 255) == 32):
            mut sb := strbuf_new(i + 1)
            if i > 0: strbuf_push_bytes(&sb, p, i)
            res := strbuf_finish(&sb)
            strbuf_free(&sb)
            return res
        i += 1
    return s

fn ym_find_colon(s: string) -> int:
    n := len(s)
    p := str_cstr(s)
    mut in_s := 0
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34 or c == 39: in_s = 1 - in_s
        elif in_s == 0 and c == 58:
            if i + 1 >= n or (ptr_read_u8(ptr_add(p, i + 1)) & 255) == 32:
                return i
        i += 1
    return -1

struct YmCursor:
    idx: int

fn ym_parse_block(&d: JDoc, lines: vector[string], indents: vector[int], &cur: YmCursor, min_ind: int) -> int:
    if cur.idx >= lines.len():
        return jdoc_add_null(&d)
    first := lines[cur.idx]
    if len(first) >= 2 and (ptr_read_u8(str_cstr(first)) & 255) == 45 and (ptr_read_u8(ptr_add(str_cstr(first), 1)) & 255) == 32:
        arr := jdoc_add_arr(&d)
        base_ind := indents[cur.idx]
        while cur.idx < lines.len():
            if indents[cur.idx] < base_ind: break
            if indents[cur.idx] > base_ind: break
            ln := lines[cur.idx]
            if not (len(ln) >= 2 and (ptr_read_u8(str_cstr(ln)) & 255) == 45): break
            mut rest_sb := strbuf_new(len(ln))
            if len(ln) > 2: strbuf_push_bytes(&rest_sb, ptr_add(str_cstr(ln), 2), len(ln) - 2)
            rest := q_trim(strbuf_finish(&rest_sb))
            strbuf_free(&rest_sb)
            cur.idx += 1
            if rest == "":
                jdoc_arr_push(&d, arr, ym_parse_block(&d, lines, indents, &cur, base_ind + 1))
            else:
                ci := ym_find_colon(rest)
                if ci > 0:
                    obj := jdoc_add_obj(&d)
                    mut ksb := strbuf_new(ci + 1)
                    strbuf_push_bytes(&ksb, str_cstr(rest), ci)
                    k := q_strip_quotes(strbuf_finish(&ksb))
                    strbuf_free(&ksb)
                    mut vsb := strbuf_new(len(rest))
                    if ci + 1 < len(rest): strbuf_push_bytes(&vsb, ptr_add(str_cstr(rest), ci + 1), len(rest) - ci - 1)
                    v := q_trim(strbuf_finish(&vsb))
                    strbuf_free(&vsb)
                    if v == "":
                        jdoc_obj_set(&d, obj, k, ym_parse_block(&d, lines, indents, &cur, base_ind + 2))
                    else:
                        jdoc_obj_set(&d, obj, k, ym_parse_scalar(&d, v))
                    while cur.idx < lines.len() and indents[cur.idx] > base_ind:
                        sub_ln := lines[cur.idx]
                        sci := ym_find_colon(sub_ln)
                        if sci <= 0: break
                        mut sksb := strbuf_new(sci + 1)
                        strbuf_push_bytes(&sksb, str_cstr(sub_ln), sci)
                        sk := q_strip_quotes(strbuf_finish(&sksb))
                        strbuf_free(&sksb)
                        mut svsb := strbuf_new(len(sub_ln))
                        if sci + 1 < len(sub_ln): strbuf_push_bytes(&svsb, ptr_add(str_cstr(sub_ln), sci + 1), len(sub_ln) - sci - 1)
                        sv := q_trim(strbuf_finish(&svsb))
                        strbuf_free(&svsb)
                        sub_ind := indents[cur.idx]
                        cur.idx += 1
                        if sv == "":
                            jdoc_obj_set(&d, obj, sk, ym_parse_block(&d, lines, indents, &cur, sub_ind + 1))
                        else:
                            jdoc_obj_set(&d, obj, sk, ym_parse_scalar(&d, sv))
                    jdoc_arr_push(&d, arr, obj)
                else:
                    jdoc_arr_push(&d, arr, ym_parse_scalar(&d, rest))
        return arr

    obj := jdoc_add_obj(&d)
    base_ind := indents[cur.idx]
    while cur.idx < lines.len():
        if indents[cur.idx] < min_ind or indents[cur.idx] < base_ind: break
        ln := lines[cur.idx]
        ci := ym_find_colon(ln)
        if ci <= 0:
            cur.idx += 1
            continue
        mut ksb := strbuf_new(ci + 1)
        strbuf_push_bytes(&ksb, str_cstr(ln), ci)
        k := q_strip_quotes(strbuf_finish(&ksb))
        strbuf_free(&ksb)
        mut vsb := strbuf_new(len(ln))
        if ci + 1 < len(ln): strbuf_push_bytes(&vsb, ptr_add(str_cstr(ln), ci + 1), len(ln) - ci - 1)
        v := q_trim(strbuf_finish(&vsb))
        strbuf_free(&vsb)
        cur_ind := indents[cur.idx]
        cur.idx += 1
        if v == "":
            if cur.idx < lines.len() and indents[cur.idx] > cur_ind:
                jdoc_obj_set(&d, obj, k, ym_parse_block(&d, lines, indents, &cur, cur_ind + 1))
            else:
                jdoc_obj_set(&d, obj, k, jdoc_add_null(&d))
        elif len(v) >= 2 and (ptr_read_u8(str_cstr(v)) & 255) == 91:
            jd := json_parse(v, 1)
            if jd.ok != 0:
                jdoc_obj_set(&d, obj, k, tab_copy_node(&d, jd, jd.root))
            else:
                jdoc_obj_set(&d, obj, k, jdoc_add_str(&d, v))
        else:
            jdoc_obj_set(&d, obj, k, ym_parse_scalar(&d, v))
    return obj

fn yaml_parse(text: string) -> JDoc:
    mut lines := vector[string]()
    mut indents := vector[int]()
    p := str_cstr(text)
    n := len(text)
    mut pos := 0
    while pos < n:
        ls := pos
        while pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) != 10:
            pos += 1
        ll := pos - ls
        if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 10: pos += 1
        mut lsb := strbuf_new(ll + 1)
        if ll > 0: strbuf_push_bytes(&lsb, ptr_add(p, ls), ll)
        raw := ym_rtrim(ym_strip_comment(strbuf_finish(&lsb)))
        strbuf_free(&lsb)
        ind := cf_indent_spaces(raw)
        body := cf_ltrim_str(raw)
        if body != "" and body != "---" and body != "...":
            lines.push(body)
            indents.push(ind)
    mut d := jdoc_new()
    if lines.len() == 0:
        d.root = jdoc_add_obj(&d)
        return d
    mut cur := YmCursor(idx: 0)
    d.root = ym_parse_block(&d, lines, indents, &cur, 0)
    return d

fn yaml_write_node(d: JDoc, nid: int, &sb: StrBuf, depth: int):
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
        if node.vals.len() == 0:
            strbuf_push(&sb, "[]")
            return
        mut i := 0
        while i < node.vals.len():
            if i > 0: strbuf_push_char(&sb, 10)
            json_push_indent(&sb, depth, 2)
            strbuf_push(&sb, "- ")
            cn := d.nodes[node.vals[i]]
            if cn.kind == 5 and cn.keys.len() > 0:
                // Emit first key inline after "- ", rest indented
                strbuf_push(&sb, cn.keys[0] + ": ")
                c0 := d.nodes[cn.vals[0]]
                if c0.kind == 4 or c0.kind == 5:
                    strbuf_push_char(&sb, 10)
                    yaml_write_node(d, cn.vals[0], &sb, depth + 2)
                else:
                    yaml_write_node(d, cn.vals[0], &sb, depth + 2)
                mut j := 1
                while j < cn.keys.len():
                    strbuf_push_char(&sb, 10)
                    json_push_indent(&sb, depth + 1, 2)
                    strbuf_push(&sb, cn.keys[j] + ": ")
                    cj := d.nodes[cn.vals[j]]
                    if cj.kind == 4 or cj.kind == 5:
                        strbuf_push_char(&sb, 10)
                        yaml_write_node(d, cn.vals[j], &sb, depth + 2)
                    else:
                        yaml_write_node(d, cn.vals[j], &sb, depth + 2)
                    j += 1
            elif cn.kind == 4 and cn.vals.len() > 0:
                strbuf_push_char(&sb, 10)
                yaml_write_node(d, node.vals[i], &sb, depth + 1)
            else:
                yaml_write_node(d, node.vals[i], &sb, depth + 1)
            i += 1
    elif k == 5:
        if node.keys.len() == 0:
            strbuf_push(&sb, "{}")
            return
        mut i := 0
        while i < node.keys.len():
            if i > 0: strbuf_push_char(&sb, 10)
            json_push_indent(&sb, depth, 2)
            strbuf_push(&sb, node.keys[i] + ":")
            cn := d.nodes[node.vals[i]]
            if (cn.kind == 5 and cn.keys.len() > 0) or (cn.kind == 4 and cn.vals.len() > 0):
                strbuf_push_char(&sb, 10)
                yaml_write_node(d, node.vals[i], &sb, depth + 1)
            else:
                strbuf_push_char(&sb, 32)
                yaml_write_node(d, node.vals[i], &sb, depth + 1)
            i += 1

fn yaml_stringify(d: JDoc, nid: int) -> string:
    mut sb := strbuf_new(512)
    yaml_write_node(d, nid, &sb, 0)
    strbuf_push_char(&sb, 10)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res
