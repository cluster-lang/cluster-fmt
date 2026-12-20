// Tabular CSV/object-array analytics: summary, freq, sort, join, --cols, --head/--tail
import std.strbuf

fn tab_get_field(d: JDoc, obj_id: int, col: string) -> int:
    node := d.nodes[obj_id]
    if node.kind != 5: return -1
    mut i := 0
    while i < node.keys.len():
        if node.keys[i] == col:
            return node.vals[i]
        i += 1
    return -1

fn tab_collect_cols(d: JDoc) -> vector[string]:
    mut cols := vector[string]()
    root := d.nodes[d.root]
    if root.kind != 4: return cols
    mut r := 0
    while r < root.vals.len():
        rn := d.nodes[root.vals[r]]
        if rn.kind == 5:
            mut k := 0
            while k < rn.keys.len():
                key := rn.keys[k]
                mut seen := 0
                mut ci := 0
                while ci < cols.len():
                    if cols[ci] == key:
                        seen = 1
                        break
                    ci += 1
                if seen == 0: cols.push(key)
                k += 1
        r += 1
    return cols

fn tab_summary(d: JDoc) -> string:
    root := d.nodes[d.root]
    if root.kind != 4:
        return "Summary requires an array of objects or CSV.\n"
    n_rows := root.vals.len()
    cols := tab_collect_cols(d)
    mut sb := strbuf_new(512)
    strbuf_push(&sb, "Rows: " + str(n_rows) + " | Columns: " + str(cols.len()) + "\n")
    strbuf_push(&sb, "column\ttype\tnulls\tunique\tmin\tmax\tmean\n")

    mut ci := 0
    while ci < cols.len():
        col := cols[ci]
        mut nulls := 0
        mut nums := 0
        mut bools := 0
        mut strs := 0
        mut uniq := vector[string]()
        mut sum_v := 0
        mut mn := 0
        mut mx := 0
        mut s_mn := ""
        mut s_mx := ""

        mut r := 0
        while r < n_rows:
            fid := tab_get_field(d, root.vals[r], col)
            if fid < 0:
                nulls += 1
            else:
                fn_node := d.nodes[fid]
                if fn_node.kind == 0 or (fn_node.kind == 3 and fn_node.sval == ""):
                    nulls += 1
                else:
                    sv := fn_node.sval
                    mut seen := 0
                    mut ui := 0
                    while ui < uniq.len():
                        if uniq[ui] == sv:
                            seen = 1
                            break
                        ui += 1
                    if seen == 0: uniq.push(sv)
                    if fn_node.kind == 2:
                        v := q_parse_scaled(sv)
                        if nums == 0:
                            mn = v
                            mx = v
                        else:
                            if v < mn: mn = v
                            if v > mx: mx = v
                        sum_v += v
                        nums += 1
                    elif fn_node.kind == 1:
                        bools += 1
                    else:
                        if s_mn == "" or sv < s_mn: s_mn = sv
                        if s_mx == "" or sv > s_mx: s_mx = sv
                        strs += 1
            r += 1

        mut typ := "string"
        mut min_s := s_mn
        mut max_s := s_mx
        mut mean_s := "-"
        if nums > 0 and strs == 0 and bools == 0:
            typ = "number"
            min_s = q_fmt_scaled(mn)
            max_s = q_fmt_scaled(mx)
            mean_s = q_fmt_scaled(sum_v / nums)
        elif bools > 0 and strs == 0 and nums == 0:
            typ = "boolean"
            min_s = "-"
            max_s = "-"

        strbuf_push(&sb, col + "\t" + typ + "\t" + str(nulls) + "\t" + str(uniq.len()) + "\t" + min_s + "\t" + max_s + "\t" + mean_s + "\n")
        ci += 1

    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn tab_freq(d: JDoc, col: string) -> string:
    root := d.nodes[d.root]
    if root.kind != 4: return ""
    mut vals := vector[string]()
    mut cnts := vector[int]()
    mut r := 0
    while r < root.vals.len():
        fid := tab_get_field(d, root.vals[r], col)
        sv := if fid >= 0: d.nodes[fid].sval else: ""
        mut found := -1
        mut i := 0
        while i < vals.len():
            if vals[i] == sv:
                found = i
                break
            i += 1
        if found >= 0:
            cnts[found] = cnts[found] + 1
        else:
            vals.push(sv)
            cnts.push(1)
        r += 1

    // Sort descending by count
    n := vals.len()
    mut a := 1
    while a < n:
        kv := vals[a]
        kc := cnts[a]
        mut b := a - 1
        while b >= 0 and cnts[b] < kc:
            vals[b + 1] = vals[b]
            cnts[b + 1] = cnts[b]
            b -= 1
        vals[b + 1] = kv
        cnts[b + 1] = kc
        a += 1

    mut sb := strbuf_new(256)
    strbuf_push(&sb, col + "\tcount\n")
    mut i := 0
    while i < n:
        strbuf_push(&sb, vals[i] + "\t" + str(cnts[i]) + "\n")
        i += 1
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn tab_qsort(&ids: vector[int], &ks: vector[string], &kn: vector[int], lo: int, hi: int, desc: int, numeric: int):
    if lo >= hi: return
    if hi - lo <= 16:
        mut a := lo + 1
        while a <= hi:
            ki := ids[a]
            ksv := ks[a]
            knv := kn[a]
            mut b := a - 1
            while b >= lo:
                mut swap := 0
                if numeric != 0:
                    swap = if desc != 0: (if kn[b] < knv: 1 else: 0) else: (if kn[b] > knv: 1 else: 0)
                else:
                    swap = if desc != 0: (if ks[b] < ksv: 1 else: 0) else: (if ks[b] > ksv: 1 else: 0)
                if swap == 0: break
                ids[b + 1] = ids[b]
                ks[b + 1] = ks[b]
                kn[b + 1] = kn[b]
                b -= 1
            ids[b + 1] = ki
            ks[b + 1] = ksv
            kn[b + 1] = knv
            a += 1
        return

    mid := lo + ((hi - lo) >> 1)
    piv_s := ks[mid]
    piv_n := kn[mid]
    mut i := lo
    mut j := hi
    while i <= j:
        while true:
            mut lt := 0
            if numeric != 0:
                lt = if desc != 0: (if kn[i] > piv_n: 1 else: 0) else: (if kn[i] < piv_n: 1 else: 0)
            else:
                lt = if desc != 0: (if ks[i] > piv_s: 1 else: 0) else: (if ks[i] < piv_s: 1 else: 0)
            if lt == 0: break
            i += 1
        while true:
            mut gt := 0
            if numeric != 0:
                gt = if desc != 0: (if kn[j] < piv_n: 1 else: 0) else: (if kn[j] > piv_n: 1 else: 0)
            else:
                gt = if desc != 0: (if ks[j] < piv_s: 1 else: 0) else: (if ks[j] > piv_s: 1 else: 0)
            if gt == 0: break
            j -= 1
        if i <= j:
            ti := ids[i]; ids[i] = ids[j]; ids[j] = ti
            ts := ks[i]; ks[i] = ks[j]; ks[j] = ts
            tn := kn[i]; kn[i] = kn[j]; kn[j] = tn
            i += 1
            j -= 1
    if lo < j: tab_qsort(&ids, &ks, &kn, lo, j, desc, numeric)
    if i < hi: tab_qsort(&ids, &ks, &kn, i, hi, desc, numeric)

fn tab_sort(&d: JDoc, col: string, desc: int, numeric: int):
    root := d.nodes[d.root]
    if root.kind != 4: return
    n := root.vals.len()
    if n <= 1: return
    mut ids := vector[int]()
    mut ks := vector[string]()
    mut kn := vector[int]()
    mut i := 0
    while i < n:
        rid := root.vals[i]
        ids.push(rid)
        fid := tab_get_field(d, rid, col)
        sv := if fid >= 0: d.nodes[fid].sval else: ""
        ks.push(sv)
        kn.push(q_parse_scaled(sv))
        i += 1

    tab_qsort(&ids, &ks, &kn, 0, n - 1, desc, numeric)

    i = 0
    while i < n:
        d.nodes[d.root].vals[i] = ids[i]
        i += 1

fn tab_copy_node(&dst: JDoc, src: JDoc, sid: int) -> int:
    sn := src.nodes[sid]
    if sn.kind == 0: return jdoc_add_null(&dst)
    if sn.kind == 1: return jdoc_add_bool(&dst, sn.ival)
    if sn.kind == 2: return jdoc_add_num(&dst, sn.sval)
    if sn.kind == 3: return jdoc_add_str(&dst, sn.sval)
    if sn.kind == 4:
        arr := jdoc_add_arr(&dst)
        mut i := 0
        while i < sn.vals.len():
            jdoc_arr_push(&dst, arr, tab_copy_node(&dst, src, sn.vals[i]))
            i += 1
        return arr
    obj := jdoc_add_obj(&dst)
    mut i := 0
    while i < sn.keys.len():
        jdoc_obj_set(&dst, obj, sn.keys[i], tab_copy_node(&dst, src, sn.vals[i]))
        i += 1
    return obj

fn tab_join(da: JDoc, db: JDoc, on_col: string) -> JDoc:
    mut out := jdoc_new()
    arr := jdoc_add_arr(&out)
    ra := da.nodes[da.root]
    rb := db.nodes[db.root]
    if ra.kind != 4 or rb.kind != 4:
        return jdoc_err("join requires array/CSV inputs", 0, 0)

    mut i := 0
    while i < ra.vals.len():
        aid := ra.vals[i]
        fa := tab_get_field(da, aid, on_col)
        if fa >= 0:
            ka := da.nodes[fa].sval
            mut j := 0
            while j < rb.vals.len():
                bid := rb.vals[j]
                fb := tab_get_field(db, bid, on_col)
                if fb >= 0 and db.nodes[fb].sval == ka:
                    merged := tab_copy_node(&out, da, aid)
                    bn := db.nodes[bid]
                    mut bk := 0
                    while bk < bn.keys.len():
                        bkey := bn.keys[bk]
                        if bkey != on_col:
                            jdoc_obj_set(&out, merged, bkey, tab_copy_node(&out, db, bn.vals[bk]))
                        bk += 1
                    jdoc_arr_push(&out, arr, merged)
                j += 1
        i += 1
    out.root = arr
    return out

fn tab_split_csv_list(s: string) -> vector[string]:
    mut out := vector[string]()
    p := str_cstr(s)
    n := len(s)
    mut start := 0
    mut i := 0
    while i <= n:
        if i == n or (ptr_read_u8(ptr_add(p, i)) & 255) == 44:
            if i > start:
                mut sb := strbuf_new(i - start + 1)
                strbuf_push_bytes(&sb, ptr_add(p, start), i - start)
                t := q_trim(strbuf_finish(&sb))
                strbuf_free(&sb)
                if t != "": out.push(t)
            start = i + 1
        i += 1
    return out

fn tab_select_cols(&d: JDoc, cols_csv: string):
    cols := tab_split_csv_list(cols_csv)
    if cols.len() == 0: return
    root := d.nodes[d.root]
    if root.kind != 4: return
    mut i := 0
    while i < root.vals.len():
        rid := root.vals[i]
        rn := d.nodes[rid]
        if rn.kind == 5:
            new_obj := jdoc_add_obj(&d)
            mut ci := 0
            while ci < cols.len():
                col := cols[ci]
                fid := tab_get_field(d, rid, col)
                if fid >= 0:
                    jdoc_obj_set(&d, new_obj, col, fid)
                else:
                    jdoc_obj_set(&d, new_obj, col, jdoc_add_null(&d))
                ci += 1
            d.nodes[d.root].vals[i] = new_obj
        i += 1

fn tab_slice_rows(&d: JDoc, head_n: int, tail_n: int):
    root := d.nodes[d.root]
    if root.kind != 4: return
    n := root.vals.len()
    mut start := 0
    mut end := n
    if head_n > 0 and head_n < end:
        end = head_n
    if tail_n > 0:
        ns := end - tail_n
        if ns > start: start = ns
    mut sliced := vector[int]()
    mut i := start
    while i < end:
        sliced.push(root.vals[i])
        i += 1
    d.nodes[d.root].vals = sliced
