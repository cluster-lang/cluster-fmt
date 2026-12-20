// jq-style query pipeline engine, structural diff, and document stats for cluster-fmt
import std.strbuf

struct QueryResult:
    ids: vector[int]
    ok: int
    err: string

fn q_trim(s: string) -> string:
    n := len(s)
    p := str_cstr(s)
    mut a := 0
    while a < n:
        c := ptr_read_u8(ptr_add(p, a)) & 255
        if c != 32 and c != 9 and c != 10 and c != 13: break
        a += 1
    mut b := n - 1
    while b >= a:
        c := ptr_read_u8(ptr_add(p, b)) & 255
        if c != 32 and c != 9 and c != 10 and c != 13: break
        b -= 1
    if b < a: return ""
    mut sb := strbuf_new(b - a + 2)
    strbuf_push_bytes(&sb, ptr_add(p, a), b - a + 1)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn q_parse_int(s: string) -> int:
    n := len(s)
    if n == 0: return 0
    p := str_cstr(s)
    mut i := 0
    mut neg := 0
    if ptr_read_u8(p) == 45:
        neg = 1
        i = 1
    mut v := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c >= 48 and c <= 57:
            v = v * 10 + (c - 48)
        i += 1
    return if neg != 0: -v else: v

// Parse numeric lexeme into scaled fixed-point (x10000) for exact comparison/sorting/sum
fn q_parse_scaled(s: string) -> int:
    n := len(s)
    if n == 0: return 0
    p := str_cstr(s)
    mut i := 0
    mut neg := 0
    if ptr_read_u8(p) == 45:
        neg = 1
        i = 1
    mut whole := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c >= 48 and c <= 57:
            whole = whole * 10 + (c - 48)
            i += 1
        else:
            break
    mut frac := 0
    mut scale := 1000
    if i < n and (ptr_read_u8(ptr_add(p, i)) & 255) == 46:
        i += 1
        while i < n and scale >= 1:
            c := ptr_read_u8(ptr_add(p, i)) & 255
            if c >= 48 and c <= 57:
                frac += (c - 48) * scale
                scale = scale / 10
                i += 1
            else:
                break
    res := whole * 10000 + frac
    return if neg != 0: -res else: res

fn q_fmt_scaled(v: int) -> string:
    mut av := v
    mut sign := ""
    if av < 0:
        sign = "-"
        av = -av
    whole := av / 10000
    frac := av % 10000
    if frac == 0:
        return sign + str(whole)
    mut f := frac
    mut d4 := f % 10; f = f / 10
    mut d3 := f % 10; f = f / 10
    mut d2 := f % 10; f = f / 10
    d1 := f % 10
    mut fs := str(d1)
    if d2 != 0 or d3 != 0 or d4 != 0: fs = fs + str(d2)
    if d3 != 0 or d4 != 0: fs = fs + str(d3)
    if d4 != 0: fs = fs + str(d4)
    return sign + str(whole) + "." + fs

fn q_str_contains(hay: string, needle: string) -> int:
    hn := len(hay)
    nn := len(needle)
    if nn == 0: return 1
    if nn > hn: return 0
    hp := str_cstr(hay)
    np := str_cstr(needle)
    mut i := 0
    while i <= hn - nn:
        mut j := 0
        while j < nn and (ptr_read_u8(ptr_add(hp, i + j)) & 255) == (ptr_read_u8(ptr_add(np, j)) & 255):
            j += 1
        if j == nn: return 1
        i += 1
    return 0

fn q_split_pipes(expr: string) -> vector[string]:
    mut parts := vector[string]()
    p := str_cstr(expr)
    n := len(expr)
    mut start := 0
    mut depth := 0
    mut in_str := 0
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34 and (i == 0 or (ptr_read_u8(ptr_add(p, i - 1)) & 255) != 92):
            in_str = 1 - in_str
        elif in_str == 0:
            if c == 40 or c == 91: depth += 1
            elif c == 41 or c == 93:
                if depth > 0: depth -= 1
            elif c == 124 and depth == 0:
                mut sb := strbuf_new(i - start + 1)
                if i > start: strbuf_push_bytes(&sb, ptr_add(p, start), i - start)
                seg := q_trim(strbuf_finish(&sb))
                strbuf_free(&sb)
                if seg != "": parts.push(seg)
                start = i + 1
        i += 1
    if start < n:
        mut sb := strbuf_new(n - start + 1)
        strbuf_push_bytes(&sb, ptr_add(p, start), n - start)
        seg := q_trim(strbuf_finish(&sb))
        strbuf_free(&sb)
        if seg != "": parts.push(seg)
    return parts

fn q_eval_path_only(&d: JDoc, start_ids: vector[int], seg: string) -> QueryResult:
    mut cur := start_ids
    p := str_cstr(seg)
    n := len(seg)
    mut pos := 0
    if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 46:
        pos += 1
    while pos < n:
        c := ptr_read_u8(ptr_add(p, pos)) & 255
        if c == 32 or c == 9 or c == 46:
            pos += 1
            continue
        if c == 91:
            pos += 1
            mut sb := strbuf_new(16)
            while pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) != 93:
                strbuf_push_char(&sb, ptr_read_u8(ptr_add(p, pos)) & 255)
                pos += 1
            if pos >= n:
                strbuf_free(&sb)
                return QueryResult(ids: vector[int](), ok: 0, err: "unclosed '[' in query")
            pos += 1
            inner := strbuf_finish(&sb)
            strbuf_free(&sb)
            mut nxt := vector[int]()
            mut ci := 0
            while ci < cur.len():
                node := d.nodes[cur[ci]]
                if inner == "":
                    if node.kind == 4 or node.kind == 5:
                        mut j := 0
                        while j < node.vals.len():
                            nxt.push(node.vals[j])
                            j += 1
                else:
                    idx := q_parse_int(inner)
                    if node.kind == 4:
                        alen := node.vals.len()
                        ri := if idx < 0: (alen + idx) else: idx
                        if ri >= 0 and ri < alen: nxt.push(node.vals[ri])
                ci += 1
            cur = nxt
        else:
            mut sb := strbuf_new(32)
            while pos < n:
                ch := ptr_read_u8(ptr_add(p, pos)) & 255
                if ch == 46 or ch == 91 or ch == 32 or ch == 40: break
                strbuf_push_char(&sb, ch)
                pos += 1
            name := strbuf_finish(&sb)
            strbuf_free(&sb)

            mut is_call := 0
            mut arg_str := ""
            if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 40:
                is_call = 1
                pos += 1
                mut asb := strbuf_new(32)
                mut depth := 1
                while pos < n and depth > 0:
                    ch := ptr_read_u8(ptr_add(p, pos)) & 255
                    if ch == 40: depth += 1
                    elif ch == 41:
                        depth -= 1
                        if depth == 0:
                            pos += 1
                            break
                    strbuf_push_char(&asb, ch)
                    pos += 1
                arg_str = q_trim(strbuf_finish(&asb))
                strbuf_free(&asb)

            if is_call != 0:
                return q_eval_func(&d, cur, name, arg_str)
            mut nxt := vector[int]()
            mut ci := 0
            while ci < cur.len():
                node := d.nodes[cur[ci]]
                if node.kind == 5:
                    mut k := 0
                    while k < node.keys.len():
                        if node.keys[k] == name:
                            nxt.push(node.vals[k])
                            break
                        k += 1
                ci += 1
            cur = nxt
    return QueryResult(ids: cur, ok: 1, err: "")

fn q_strip_quotes(s: string) -> string:
    t := q_trim(s)
    n := len(t)
    if n >= 2:
        p := str_cstr(t)
        c0 := ptr_read_u8(p) & 255
        c1 := ptr_read_u8(ptr_add(p, n - 1)) & 255
        if (c0 == 34 and c1 == 34) or (c0 == 39 and c1 == 39):
            mut sb := strbuf_new(n)
            strbuf_push_bytes(&sb, ptr_add(p, 1), n - 2)
            res := strbuf_finish(&sb)
            strbuf_free(&sb)
            return res
    return t

fn q_eval_cond(&d: JDoc, nid: int, cond: string) -> int:
    c := q_trim(cond)
    if c == "": return 1
    // Check operators: ==, !=, >=, <=, >, <
    ops := ["==", "!=", ">=", "<=", ">", "<"]
    p := str_cstr(c)
    n := len(c)
    mut oi := 0
    while oi < 6:
        op: string = ops[oi]
        on := len(op)
        mut in_str := 0
        mut i := 0
        while i <= n - on:
            ch := ptr_read_u8(ptr_add(p, i)) & 255
            if ch == 34: in_str = 1 - in_str
            if in_str == 0:
                mut m := 1
                mut j := 0
                while j < on:
                    if (ptr_read_u8(ptr_add(p, i + j)) & 255) != (ptr_read_u8(ptr_add(str_cstr(op), j)) & 255):
                        m = 0
                        break
                    j += 1
                if m != 0:
                    mut lsb := strbuf_new(i + 1)
                    if i > 0: strbuf_push_bytes(&lsb, p, i)
                    lhs := q_trim(strbuf_finish(&lsb))
                    strbuf_free(&lsb)
                    mut rsb := strbuf_new(n - i)
                    if i + on < n: strbuf_push_bytes(&rsb, ptr_add(p, i + on), n - i - on)
                    rhs := q_trim(strbuf_finish(&rsb))
                    strbuf_free(&rsb)

                    mut base := vector[int]()
                    base.push(nid)
                    lr := q_eval_stage(&d, base, lhs)
                    if lr.ok == 0 or lr.ids.len() == 0: return 0
                    ln := d.nodes[lr.ids[0]]
                    r_clean := q_strip_quotes(rhs)
                    if op == "==":
                        if ln.kind == 3: return if ln.sval == r_clean: 1 else: 0
                        if ln.kind == 2: return if q_parse_scaled(ln.sval) == q_parse_scaled(r_clean): 1 else: 0
                        return if ln.sval == r_clean: 1 else: 0
                    elif op == "!=":
                        if ln.kind == 3: return if ln.sval != r_clean: 1 else: 0
                        if ln.kind == 2: return if q_parse_scaled(ln.sval) != q_parse_scaled(r_clean): 1 else: 0
                        return if ln.sval != r_clean: 1 else: 0
                    elif op == ">=":
                        return if q_parse_scaled(ln.sval) >= q_parse_scaled(r_clean): 1 else: 0
                    elif op == "<=":
                        return if q_parse_scaled(ln.sval) <= q_parse_scaled(r_clean): 1 else: 0
                    elif op == ">":
                        return if q_parse_scaled(ln.sval) > q_parse_scaled(r_clean): 1 else: 0
                    elif op == "<":
                        return if q_parse_scaled(ln.sval) < q_parse_scaled(r_clean): 1 else: 0
            i += 1
        oi += 1

    // Truthiness check (e.g. select(.active))
    mut base := vector[int]()
    base.push(nid)
    lr := q_eval_stage(&d, base, c)
    if lr.ok == 0 or lr.ids.len() == 0: return 0
    ln := d.nodes[lr.ids[0]]
    if ln.kind == 0: return 0
    if ln.kind == 1: return ln.ival
    if ln.kind == 3: return if ln.sval != "": 1 else: 0
    return 1

fn q_eval_func(&d: JDoc, cur: vector[int], name: string, arg_str: string) -> QueryResult:
    mut nxt := vector[int]()
    if name == "sum" or name == "avg" or name == "min" or name == "max" or name == "count":
        mut vals := vector[int]()
        mut is_num := 1
        mut ci := 0
        while ci < cur.len():
            node := d.nodes[cur[ci]]
            if node.kind == 4:
                mut j := 0
                while j < node.vals.len():
                    cn := d.nodes[node.vals[j]]
                    if cn.kind == 2: vals.push(q_parse_scaled(cn.sval))
                    j += 1
            elif node.kind == 2:
                vals.push(q_parse_scaled(node.sval))
            ci += 1
        if name == "count":
            mut cnt_v := cur.len()
            if cur.len() == 1:
                cnode := d.nodes[cur[0]]
                if cnode.kind == 4:
                    cnt_v = cnode.vals.len()
            nxt.push(jdoc_add_num(&d, str(cnt_v)))
            return QueryResult(ids: nxt, ok: 1, err: "")
        if vals.len() == 0:
            nxt.push(jdoc_add_null(&d))
            return QueryResult(ids: nxt, ok: 1, err: "")
        mut total := 0
        mut mn := vals[0]
        mut mx := vals[0]
        mut i := 0
        while i < vals.len():
            v := vals[i]
            total += v
            if v < mn: mn = v
            if v > mx: mx = v
            i += 1
        if name == "sum": nxt.push(jdoc_add_num(&d, q_fmt_scaled(total)))
        elif name == "avg": nxt.push(jdoc_add_num(&d, q_fmt_scaled(total / vals.len())))
        elif name == "min": nxt.push(jdoc_add_num(&d, q_fmt_scaled(mn)))
        elif name == "max": nxt.push(jdoc_add_num(&d, q_fmt_scaled(mx)))
        return QueryResult(ids: nxt, ok: 1, err: "")

    mut ci := 0
    while ci < cur.len():
        nid := cur[ci]
        node := d.nodes[nid]
        if name == "len":
            mut lval := 0
            if node.kind == 3: lval = len(node.sval)
            elif node.kind == 4: lval = node.vals.len()
            elif node.kind == 5: lval = node.keys.len()
            nxt.push(jdoc_add_num(&d, str(lval)))
        elif name == "keys":
            arr := jdoc_add_arr(&d)
            if node.kind == 5:
                mut k := 0
                while k < node.keys.len():
                    jdoc_arr_push(&d, arr, jdoc_add_str(&d, node.keys[k]))
                    k += 1
            nxt.push(arr)
        elif name == "type":
            nxt.push(jdoc_add_str(&d, jdoc_type_name(node.kind)))
        elif name == "first":
            if node.kind == 4 and node.vals.len() > 0: nxt.push(node.vals[0])
        elif name == "last":
            if node.kind == 4 and node.vals.len() > 0: nxt.push(node.vals[node.vals.len() - 1])
        elif name == "select":
            if q_eval_cond(&d, nid, arg_str) != 0:
                nxt.push(nid)
        elif name == "contains":
            sub_needle := q_strip_quotes(arg_str)
            mut has_sub := 0
            if node.kind == 3:
                has_sub = q_str_contains(node.sval, sub_needle)
            nxt.push(jdoc_add_bool(&d, has_sub))
        elif name == "map":
            if node.kind == 4:
                arr := jdoc_add_arr(&d)
                mut j := 0
                while j < node.vals.len():
                    mut sub := vector[int]()
                    sub.push(node.vals[j])
                    mr := q_eval_stage(&d, sub, arg_str)
                    if mr.ok == 0: return mr
                    mut k := 0
                    while k < mr.ids.len():
                        jdoc_arr_push(&d, arr, mr.ids[k])
                        k += 1
                    j += 1
                nxt.push(arr)
        elif name == "sort_by":
            if node.kind == 4:
                n_el := node.vals.len()
                mut ids_copy := vector[int]()
                mut keys_s := vector[string]()
                mut keys_n := vector[int]()
                mut is_num := 1
                mut j := 0
                while j < n_el:
                    cid := node.vals[j]
                    ids_copy.push(cid)
                    mut sub := vector[int]()
                    sub.push(cid)
                    kr := q_eval_stage(&d, sub, arg_str)
                    if kr.ok != 0 and kr.ids.len() > 0:
                        kn := d.nodes[kr.ids[0]]
                        keys_s.push(kn.sval)
                        keys_n.push(q_parse_scaled(kn.sval))
                        if kn.kind != 2: is_num = 0
                    else:
                        keys_s.push("")
                        keys_n.push(0)
                        is_num = 0
                    j += 1
                mut a := 1
                while a < n_el:
                    ki := ids_copy[a]
                    ks := keys_s[a]
                    knv := keys_n[a]
                    mut b := a - 1
                    while b >= 0:
                        gt := if is_num != 0: (keys_n[b] > knv) else: (keys_s[b] > ks)
                        if not gt: break
                        ids_copy[b + 1] = ids_copy[b]
                        keys_s[b + 1] = keys_s[b]
                        keys_n[b + 1] = keys_n[b]
                        b -= 1
                    ids_copy[b + 1] = ki
                    keys_s[b + 1] = ks
                    keys_n[b + 1] = knv
                    a += 1
                arr := jdoc_add_arr(&d)
                j = 0
                while j < n_el:
                    jdoc_arr_push(&d, arr, ids_copy[j])
                    j += 1
                nxt.push(arr)
        elif name == "unique_by":
            if node.kind == 4:
                arr := jdoc_add_arr(&d)
                mut seen := vector[string]()
                mut j := 0
                while j < node.vals.len():
                    cid := node.vals[j]
                    mut sub := vector[int]()
                    sub.push(cid)
                    kr := q_eval_stage(&d, sub, arg_str)
                    mut kv := ""
                    if kr.ok != 0 and kr.ids.len() > 0:
                        kn := d.nodes[kr.ids[0]]
                        kv = kn.sval
                    mut dup := 0
                    mut si := 0
                    while si < seen.len():
                        if seen[si] == kv:
                            dup = 1
                            break
                        si += 1
                    if dup == 0:
                        seen.push(kv)
                        jdoc_arr_push(&d, arr, cid)
                    j += 1
                nxt.push(arr)
        else:
            return QueryResult(ids: vector[int](), ok: 0, err: ("unknown query function: " + name + "()"))
        ci += 1
    return QueryResult(ids: nxt, ok: 1, err: "")

fn q_eval_stage(&d: JDoc, start_ids: vector[int], stage: string) -> QueryResult:
    s := q_trim(stage)
    if s == "" or s == ".":
        return QueryResult(ids: start_ids, ok: 1, err: "")
    return q_eval_path_only(&d, start_ids, s)

fn q_eval(&d: JDoc, expr: string) -> QueryResult:
    mut cur := vector[int]()
    cur.push(d.root)
    stages := q_split_pipes(expr)
    mut i := 0
    while i < stages.len():
        r := q_eval_stage(&d, cur, stages[i])
        if r.ok == 0: return r
        cur = r.ids
        i += 1
    return QueryResult(ids: cur, ok: 1, err: "")

fn diff_walk(a: JDoc, aid: int, b: JDoc, bid: int, path: string, &diffs: vector[string]):
    na := a.nodes[aid]
    nb := b.nodes[bid]
    if na.kind != nb.kind:
        diffs.push("~ " + path + ": type " + jdoc_type_name(na.kind) + " -> " + jdoc_type_name(nb.kind))
        return
    k := na.kind
    if k == 0: return
    if k == 1 or k == 2:
        if na.sval != nb.sval:
            diffs.push("~ " + path + ": " + na.sval + " -> " + nb.sval)
        return
    if k == 3:
        if na.sval != nb.sval:
            diffs.push("~ " + path + ": \"" + na.sval + "\" -> \"" + nb.sval + "\"")
        return
    if k == 4:
        la := na.vals.len()
        lb := nb.vals.len()
        min_l := if la < lb: la else: lb
        mut i := 0
        while i < min_l:
            diff_walk(a, na.vals[i], b, nb.vals[i], path + "[" + str(i) + "]", &diffs)
            i += 1
        while i < la:
            diffs.push("- " + path + "[" + str(i) + "]")
            i += 1
        while i < lb:
            diffs.push("+ " + path + "[" + str(i) + "]")
            i += 1
        return
    if k == 5:
        mut i := 0
        while i < na.keys.len():
            key := na.keys[i]
            mut found := -1
            mut j := 0
            while j < nb.keys.len():
                if nb.keys[j] == key:
                    found = nb.vals[j]
                    break
                j += 1
            subp := if path == "$": ("." + key) else: (path + "." + key)
            if found < 0:
                diffs.push("- " + subp)
            else:
                diff_walk(a, na.vals[i], b, found, subp, &diffs)
            i += 1
        mut j := 0
        while j < nb.keys.len():
            key := nb.keys[j]
            mut found := 0
            i = 0
            while i < na.keys.len():
                if na.keys[i] == key:
                    found = 1
                    break
                i += 1
            if found == 0:
                subp := if path == "$": ("." + key) else: (path + "." + key)
                diffs.push("+ " + subp)
            j += 1

struct DocStats:
    total_nodes: int
    objects: int
    arrays: int
    strings: int
    numbers: int
    bools: int
    nulls: int
    total_keys: int
    max_depth: int

fn stats_walk(d: JDoc, nid: int, depth: int, &st: DocStats):
    st.total_nodes += 1
    if depth > st.max_depth:
        st.max_depth = depth
    node := d.nodes[nid]
    k := node.kind
    if k == 0: st.nulls += 1
    elif k == 1: st.bools += 1
    elif k == 2: st.numbers += 1
    elif k == 3: st.strings += 1
    elif k == 4:
        st.arrays += 1
        mut i := 0
        while i < node.vals.len():
            stats_walk(d, node.vals[i], depth + 1, &st)
            i += 1
    elif k == 5:
        st.objects += 1
        st.total_keys += node.keys.len()
        mut i := 0
        while i < node.vals.len():
            stats_walk(d, node.vals[i], depth + 1, &st)
            i += 1
