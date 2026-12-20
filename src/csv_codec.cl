// RFC 4180 CSV/TSV parser and serializer
import std.strbuf

fn csv_is_num_lex(s: string) -> int:
    n := len(s)
    if n == 0: return 0
    p := str_cstr(s)
    mut i := 0
    if ptr_read_u8(p) == 45:
        i = 1
        if i >= n: return 0
    c0 := ptr_read_u8(ptr_add(p, i)) & 255
    if c0 == 48:
        i += 1
        if i < n and (ptr_read_u8(ptr_add(p, i)) & 255) >= 48 and (ptr_read_u8(ptr_add(p, i)) & 255) <= 57:
            return 0 // leading zero like "007" stays string
    elif c0 >= 49 and c0 <= 57:
        i += 1
        while i < n:
            c := ptr_read_u8(ptr_add(p, i)) & 255
            if c >= 48 and c <= 57:
                i += 1
            else:
                break
    else:
        return 0

    if i < n and (ptr_read_u8(ptr_add(p, i)) & 255) == 46:
        i += 1
        if i >= n: return 0
        d := ptr_read_u8(ptr_add(p, i)) & 255
        if d < 48 or d > 57: return 0
        while i < n:
            c := ptr_read_u8(ptr_add(p, i)) & 255
            if c >= 48 and c <= 57:
                i += 1
            else:
                break

    if i < n:
        ec := ptr_read_u8(ptr_add(p, i)) & 255
        if ec == 101 or ec == 69:
            i += 1
            if i < n:
                sc := ptr_read_u8(ptr_add(p, i)) & 255
                if sc == 43 or sc == 45:
                    i += 1
            if i >= n: return 0
            d := ptr_read_u8(ptr_add(p, i)) & 255
            if d < 48 or d > 57: return 0
            while i < n:
                c := ptr_read_u8(ptr_add(p, i)) & 255
                if c >= 48 and c <= 57:
                    i += 1
                else:
                    return 0
    return if i == n: 1 else: 0

fn csv_infer_node(&d: JDoc, cell: string, quoted: int, raw_strings: int) -> int:
    if raw_strings != 0 or quoted != 0:
        return jdoc_add_str(&d, cell)
    if cell == "true":
        return jdoc_add_bool(&d, 1)
    if cell == "false":
        return jdoc_add_bool(&d, 0)
    if cell == "null":
        return jdoc_add_null(&d)
    if csv_is_num_lex(cell) != 0:
        return jdoc_add_num(&d, cell)
    return jdoc_add_str(&d, cell)

fn csv_parse(text: string, delim: int, has_header: int, raw_strings: int) -> JDoc:
    mut d := jdoc_new()
    root_arr := jdoc_add_arr(&d)
    p := str_cstr(text)
    n := len(text)
    mut pos := 0
    if n >= 3 and (ptr_read_u8(p) & 255) == 239 and (ptr_read_u8(ptr_add(p, 1)) & 255) == 187 and (ptr_read_u8(ptr_add(p, 2)) & 255) == 191:
        pos = 3

    mut headers := vector[string]()
    mut row_idx := 0
    mut line := 1

    while pos < n:
        mut row_vals := vector[string]()
        mut row_quoted := vector[int]()
        while true:
            mut sb := strbuf_new(32)
            mut quoted := 0
            if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 34:
                quoted = 1
                pos += 1
                mut closed := 0
                while pos < n:
                    c := ptr_read_u8(ptr_add(p, pos)) & 255
                    pos += 1
                    if c == 10: line += 1
                    if c == 34:
                        if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 34:
                            strbuf_push_char(&sb, 34)
                            pos += 1
                        else:
                            closed = 1
                            break
                    else:
                        strbuf_push_char(&sb, c)
                if closed == 0:
                    strbuf_free(&sb)
                    return jdoc_err("unterminated quoted CSV field", line, 1)
                // Skip trailing spaces before delimiter/newline
                while pos < n:
                    c := ptr_read_u8(ptr_add(p, pos)) & 255
                    if c == 32 or c == 9:
                        if c == delim: break
                        pos += 1
                    else:
                        break
            else:
                while pos < n:
                    c := ptr_read_u8(ptr_add(p, pos)) & 255
                    if c == delim or c == 10 or c == 13:
                        break
                    strbuf_push_char(&sb, c)
                    pos += 1

            cell := strbuf_finish(&sb)
            strbuf_free(&sb)
            row_vals.push(cell)
            row_quoted.push(quoted)

            if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == delim:
                pos += 1
                // If line ends right after delimiter, push empty trailing cell
                if pos >= n or (ptr_read_u8(ptr_add(p, pos)) & 255) == 10 or (ptr_read_u8(ptr_add(p, pos)) & 255) == 13:
                    row_vals.push("")
                    row_quoted.push(0)
                    if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 13:
                        pos += 1
                    if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 10:
                        pos += 1
                        line += 1
                    break
            else:
                if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 13:
                    pos += 1
                if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 10:
                    pos += 1
                    line += 1
                break

        // Ignore trailing empty line
        if row_vals.len() == 1 and row_vals[0] == "" and pos >= n:
            break

        if has_header != 0 and row_idx == 0:
            mut hi := 0
            while hi < row_vals.len():
                headers.push(row_vals[hi])
                hi += 1
        elif has_header != 0:
            obj_id := jdoc_add_obj(&d)
            mut ci := 0
            while ci < row_vals.len():
                key := if ci < headers.len(): headers[ci] else: ("col_" + str(ci))
                vid := csv_infer_node(&d, row_vals[ci], row_quoted[ci], raw_strings)
                jdoc_obj_set(&d, obj_id, key, vid)
                ci += 1
            // Fill missing trailing columns as empty string
            while ci < headers.len():
                vid := jdoc_add_str(&d, "")
                jdoc_obj_set(&d, obj_id, headers[ci], vid)
                ci += 1
            jdoc_arr_push(&d, root_arr, obj_id)
        else:
            arr_id := jdoc_add_arr(&d)
            mut ci := 0
            while ci < row_vals.len():
                vid := csv_infer_node(&d, row_vals[ci], row_quoted[ci], raw_strings)
                jdoc_arr_push(&d, arr_id, vid)
                ci += 1
            jdoc_arr_push(&d, root_arr, arr_id)

        row_idx += 1

    d.root = root_arr
    return d

fn csv_push_cell(&sb: StrBuf, s: string, delim: int):
    n := len(s)
    p := str_cstr(s)
    mut need_q := 0
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == delim or c == 34 or c == 10 or c == 13:
            need_q = 1
            break
        i += 1
    if need_q == 0:
        strbuf_push(&sb, s)
        return
    strbuf_push_char(&sb, 34)
    i = 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34:
            strbuf_push(&sb, "\"\"")
        else:
            strbuf_push_char(&sb, c)
        i += 1
    strbuf_push_char(&sb, 34)

fn csv_node_to_cell(d: JDoc, nid: int) -> string:
    node := d.nodes[nid]
    if node.kind == 0: return ""
    if node.kind == 1 or node.kind == 2 or node.kind == 3:
        return node.sval
    return json_stringify(d, nid, 0, 0)

fn csv_stringify(d: JDoc, nid: int, delim: int) -> string:
    mut sb := strbuf_new(1024)
    root := d.nodes[nid]
    if root.kind == 5:
        // Single object -> header row + 1 data row
        mut i := 0
        n := root.keys.len()
        while i < n:
            if i > 0: strbuf_push_char(&sb, delim)
            csv_push_cell(&sb, root.keys[i], delim)
            i += 1
        strbuf_push_char(&sb, 10)
        i = 0
        while i < n:
            if i > 0: strbuf_push_char(&sb, delim)
            csv_push_cell(&sb, csv_node_to_cell(d, root.vals[i]), delim)
            i += 1
        strbuf_push_char(&sb, 10)
        res := strbuf_finish(&sb)
        strbuf_free(&sb)
        return res

    if root.kind != 4:
        csv_push_cell(&sb, csv_node_to_cell(d, nid), delim)
        strbuf_push_char(&sb, 10)
        res := strbuf_finish(&sb)
        strbuf_free(&sb)
        return res

    n_rows := root.vals.len()
    if n_rows == 0:
        strbuf_free(&sb)
        return ""

    first := d.nodes[root.vals[0]]
    if first.kind == 5:
        // Collect union of keys across all object rows
        mut cols := vector[string]()
        mut r := 0
        while r < n_rows:
            row_n := d.nodes[root.vals[r]]
            if row_n.kind == 5:
                mut k := 0
                while k < row_n.keys.len():
                    key := row_n.keys[k]
                    mut seen := 0
                    mut ci := 0
                    while ci < cols.len():
                        if cols[ci] == key:
                            seen = 1
                            break
                        ci += 1
                    if seen == 0:
                        cols.push(key)
                    k += 1
            r += 1

        mut ci := 0
        while ci < cols.len():
            if ci > 0: strbuf_push_char(&sb, delim)
            csv_push_cell(&sb, cols[ci], delim)
            ci += 1
        strbuf_push_char(&sb, 10)

        r = 0
        while r < n_rows:
            row_n := d.nodes[root.vals[r]]
            ci = 0
            while ci < cols.len():
                if ci > 0: strbuf_push_char(&sb, delim)
                if row_n.kind == 5:
                    col_k := cols[ci]
                    mut found := -1
                    mut k := 0
                    while k < row_n.keys.len():
                        if row_n.keys[k] == col_k:
                            found = row_n.vals[k]
                            break
                        k += 1
                    if found >= 0:
                        csv_push_cell(&sb, csv_node_to_cell(d, found), delim)
                ci += 1
            strbuf_push_char(&sb, 10)
            r += 1
    else:
        // Array of arrays (or scalars)
        mut r := 0
        while r < n_rows:
            row_n := d.nodes[root.vals[r]]
            if row_n.kind == 4:
                mut ci := 0
                while ci < row_n.vals.len():
                    if ci > 0: strbuf_push_char(&sb, delim)
                    csv_push_cell(&sb, csv_node_to_cell(d, row_n.vals[ci]), delim)
                    ci += 1
            else:
                csv_push_cell(&sb, csv_node_to_cell(d, root.vals[r]), delim)
            strbuf_push_char(&sb, 10)
            r += 1

    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res
