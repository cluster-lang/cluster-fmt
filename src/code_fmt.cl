// Cluster (.cl / .zk) source code formatter
import std.strbuf

fn cf_rtrim(s: string) -> string:
    n := len(s)
    p := str_cstr(s)
    mut b := n - 1
    while b >= 0:
        c := ptr_read_u8(ptr_add(p, b)) & 255
        if c != 32 and c != 9 and c != 13: break
        b -= 1
    if b < 0: return ""
    mut sb := strbuf_new(b + 2)
    strbuf_push_bytes(&sb, p, b + 1)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn cf_indent_spaces(s: string) -> int:
    n := len(s)
    p := str_cstr(s)
    mut a := 0
    mut sp := 0
    while a < n:
        c := ptr_read_u8(ptr_add(p, a)) & 255
        if c == 32:
            sp += 1
            a += 1
        elif c == 9:
            sp += 4
            a += 1
        else:
            break
    return sp

fn cf_ltrim_str(s: string) -> string:
    n := len(s)
    p := str_cstr(s)
    mut a := 0
    while a < n:
        c := ptr_read_u8(ptr_add(p, a)) & 255
        if c == 32 or c == 9:
            a += 1
        else:
            break
    if a >= n: return ""
    mut sb := strbuf_new(n - a + 1)
    strbuf_push_bytes(&sb, ptr_add(p, a), n - a)
    res := strbuf_finish(&sb)
    strbuf_free(&sb)
    return res

fn cf_ends_with_colon_code(s: string) -> int:
    // Strip trailing // comment outside string literals, then check if trimmed ends with ':'
    n := len(s)
    p := str_cstr(s)
    mut in_str := 0
    mut end := n
    mut i := 0
    while i < n:
        c := ptr_read_u8(ptr_add(p, i)) & 255
        if c == 34 and (i == 0 or (ptr_read_u8(ptr_add(p, i - 1)) & 255) != 92):
            in_str = 1 - in_str
        elif in_str == 0 and c == 47 and i + 1 < n and (ptr_read_u8(ptr_add(p, i + 1)) & 255) == 47:
            end = i
            break
        i += 1
    mut j := end - 1
    while j >= 0:
        c := ptr_read_u8(ptr_add(p, j)) & 255
        if c != 32 and c != 9: break
        j -= 1
    if j >= 0 and (ptr_read_u8(ptr_add(p, j)) & 255) == 58:
        return 1
    return 0

fn cf_starts_with_kw(s: string, kw: string) -> int:
    sn := len(s)
    kn := len(kw)
    if sn < kn: return 0
    sp := str_cstr(s)
    kp := str_cstr(kw)
    mut i := 0
    while i < kn:
        if (ptr_read_u8(ptr_add(sp, i)) & 255) != (ptr_read_u8(ptr_add(kp, i)) & 255):
            return 0
        i += 1
    if sn == kn: return 1
    nxt := ptr_read_u8(ptr_add(sp, kn)) & 255
    if nxt == 32 or nxt == 58 or nxt == 9 or nxt == 40: return 1
    return 0

fn format_cluster_source(text: string, indent_w: int) -> string:
    step := if indent_w > 0: indent_w else: 4
    p := str_cstr(text)
    n := len(text)
    mut sb := strbuf_new(n + 128)
    mut blank_run := 0
    mut pos := 0

    // Track original indentation stack so relative indentation is normalized cleanly to step-width
    mut ind_stack := vector[int]()
    ind_stack.push(0)
    mut stack_len := 1

    while pos < n:
        line_start := pos
        while pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) != 10:
            pos += 1
        line_len := pos - line_start
        if pos < n and (ptr_read_u8(ptr_add(p, pos)) & 255) == 10:
            pos += 1

        mut lsb := strbuf_new(line_len + 1)
        if line_len > 0: strbuf_push_bytes(&lsb, ptr_add(p, line_start), line_len)
        raw_line := cf_rtrim(strbuf_finish(&lsb))
        strbuf_free(&lsb)

        orig_sp := cf_indent_spaces(raw_line)
        body := cf_ltrim_str(raw_line)
        if body == "":
            blank_run += 1
            if blank_run <= 1 and sb.len > 0:
                strbuf_push_char(&sb, 10)
            continue
        blank_run = 0

        // Normalize indentation level from original space count
        top_orig := ind_stack[stack_len - 1]
        if orig_sp > top_orig:
            if stack_len < ind_stack.len():
                ind_stack[stack_len] = orig_sp
            else:
                ind_stack.push(orig_sp)
            stack_len += 1
        elif orig_sp < top_orig:
            while stack_len > 1 and ind_stack[stack_len - 1] > orig_sp:
                stack_len -= 1

        lvl := stack_len - 1
        mut k := 0
        while k < lvl * step:
            strbuf_push_char(&sb, 32)
            k += 1
        strbuf_push(&sb, body)
        strbuf_push_char(&sb, 10)

    raw_out := strbuf_finish(&sb)
    strbuf_free(&sb)
    // Strip all trailing whitespace/newlines and add a single trailing newline
    mut end_i := len(raw_out) - 1
    rp := str_cstr(raw_out)
    while end_i >= 0:
        ec := ptr_read_u8(ptr_add(rp, end_i)) & 255
        if ec != 32 and ec != 9 and ec != 10 and ec != 13: break
        end_i -= 1
    if end_i < 0: return "\n"
    mut osb := strbuf_new(end_i + 3)
    strbuf_push_bytes(&osb, rp, end_i + 1)
    strbuf_push_char(&osb, 10)
    res := strbuf_finish(&osb)
    strbuf_free(&osb)
    return res
