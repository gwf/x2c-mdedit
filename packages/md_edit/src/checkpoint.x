// Portable editor state. File identity and checkpoint storage belong to the host.
typedef struct CheckpointReader {
  const unsigned char *next;
  size_t left;
  bool valid;
} CheckpointReader;

static void put_uint(Block out, unsigned value) {
  const unsigned char bytes[] = {value, value >> 8, value >> 16, value >> 24};
  out.append((const char *)bytes, sizeof bytes);
}

static const unsigned char *take(CheckpointReader &in, size_t size) {
  if (!in.valid || size > in.left) {
    in.valid = false;
    return NULL;
  }
  const unsigned char *bytes = in.next;
  in.next += size;
  in.left -= size;
  return bytes;
}

static int get_uint(CheckpointReader &in, int maximum) {
  const unsigned char *bytes = take(in, 4);
  if (!bytes) return 0;
  unsigned value = bytes[0] | ((unsigned)bytes[1] << 8) |
    ((unsigned)bytes[2] << 16) | ((unsigned)bytes[3] << 24);
  if (value <= (unsigned)maximum) return (int)value;
  in.valid = false;
  return 0;
}

static unsigned checksum(const void *data, size_t length) {
  const unsigned char *bytes = data;
  unsigned hash = 2166136261u;
  for (size_t i = 0; i < length; i++) hash = (hash ^ bytes[i]) * 16777619u;
  return hash;
}

static void put_styles(Block out, const MdStyle *styles, int count) {
  unsigned char chunk[1024 * 7];
  while (count > 0) {
    int batch = count < 1024 ? count : 1024;
    for (int i = 0; i < batch; i++) {
      MdStyle s = styles[i];
      unsigned char *p = chunk + i * 7;
      p[0] = s.marks; p[1] = s.kind; p[2] = s.depth;
      p[3] = s.link; p[4] = s.link >> 8;
      p[5] = s.info; p[6] = s.info >> 8;
    }
    out.append((const char *)chunk, batch * 7);
    styles += batch;
    count -= batch;
  }
}

static void get_styles(CheckpointReader &in, MdDocument d, MdStyle *styles, int count) {
  const unsigned char *p = take(in, (size_t)count * 7);
  if (!p) return;
  for (int i = 0; i < count; i++, p += 7) {
    MdStyle s = {p[0], p[1], p[2], p[3] | (p[4] << 8), p[5] | (p[6] << 8)};
    if (s.marks > 15 || s.kind > MD_RAW || s.link > d.content.link_count ||
        s.info > d.content.link_count || (s.link && !d.content.links[s.link]) ||
        (s.info && !d.content.links[s.info])) {
      in.valid = false;
      return;
    }
    styles[i] = s;
  }
}

static void put_state(Block out, MdUndoState state) {
  put_uint(out, state.length);
  put_uint(out, state.source_length);
  put_uint(out, state.cursor);
  put_uint(out, state.anchor);
  put_uint(out, state.source_cursor);
  put_uint(out, state.source_anchor);
  put_styles(out, &state.typing, 1);
}

static MdUndoState get_state(CheckpointReader &in, MdDocument d) {
  MdUndoState state = {0};
  state.length = get_uint(in, MD_CAP - 1);
  state.source_length = get_uint(in, MD_SOURCE_CAP - 1);
  state.cursor = get_uint(in, state.length);
  state.anchor = get_uint(in, state.length);
  state.source_cursor = get_uint(in, state.source_length);
  state.source_anchor = get_uint(in, state.source_length);
  get_styles(in, d, &state.typing, 1);
  return state;
}

static void put_range(Block out, MdUndoRange range) {
  put_uint(out, range.at);
  put_uint(out, range.removed);
  put_uint(out, range.inserted);
}

static MdUndoRange get_range(CheckpointReader &in, int before, int after) {
  MdUndoRange range = {0};
  range.at = get_uint(in, before < after ? before : after);
  range.removed = get_uint(in, before - range.at);
  range.inserted = get_uint(in, after - range.at);
  if (before - range.removed != after - range.inserted) in.valid = false;
  return range;
}

void MdEditor.encode_checkpoint(MdEditor editor, Block out) {
  size_t start = out.len();
  MdDocument d = editor.document;
  out.append("MDS1", 4);
  put_uint(out, editor.source_view);
  put_uint(out, d.content.link_count);
  for (int i = 1; i <= d.content.link_count; i++) {
    const char *link = d.content.links[i];
    put_uint(out, link ? strlen(link) + 1 : 0);
    if (link) out.append(link, strlen(link) + 1);
  }
  put_state(out, (MdUndoState){d.content.length, d.source.length, d.cursor, d.anchor,
    d.source.cursor, d.source.anchor, d.typing});
  out.append(d.source.text ? d.source.text : "", d.source.length + 1);
  out.append(d.content.text, d.content.length + 1);
  put_styles(out, d.content.style, d.content.length + 1);
  put_uint(out, d.history.count);
  put_uint(out, d.history.at);
  for (MdUndoEdit edit = d.history.first; edit; edit = edit.next) {
    put_state(out, edit.before);
    put_state(out, edit.after);
    put_range(out, edit.visible);
    put_range(out, edit.source);
    int styles = edit.visible.removed + edit.visible.inserted;
    size_t bytes = styles + edit.source.removed + edit.source.inserted;
    put_styles(out, (const MdStyle *)edit.data, styles);
    if (bytes) out.append(edit.data + styles * sizeof(MdStyle), bytes);
  }
  const char *bytes = out.bytes;
  put_uint(out, checksum(bytes + start, out.len() - start));
}


bool MdEditor.load_checkpoint(MdEditor editor, const void *bytes, size_t length,
  char *host, size_t capacity) {
  if (editor.buffer.text || !bytes || !host || length < 8 || memcmp(bytes, "MDS1", 4)) return false;
  const unsigned char *raw = bytes;
  unsigned check = checksum(raw, length - 4);
  for (int i = 0; i < 4; i++)
    if (raw[length - 4 + i] != ((check >> (8 * i)) & 255u)) return false;

  CheckpointReader in = {raw + 4, length - 8, true};
  bool source_view = get_uint(in, 1);
  // Decode into independent storage and adopt only after all fields are read.
  MdDocument d = MdDocument.new();
  defer { if (editor.document != d) d.close(); }
  d.content.link_count = get_uint(in, MD_LINKS - 1);
  for (int i = 1; i <= d.content.link_count && in.valid; i++) {
    int size = get_uint(in, MD_SOURCE_CAP);
    if (!size) continue;
    const unsigned char *link = take(in, size);
    if (!link || link[size - 1] || memchr(link, 0, size - 1)) return false;
    d.content.links[i] = xmalloc(size);
    memcpy(d.content.links[i], link, size);
  }
  MdUndoState state = get_state(in, d);
  const unsigned char *source = take(in, state.source_length + 1);
  const unsigned char *text = take(in, state.length + 1);
  if (!text || source[state.source_length] || text[state.length] ||
      memchr(source, 0, state.source_length) || memchr(text, 0, state.length) ||
      (size_t)state.source_length >= capacity) return false;

  // Parse only to reconstruct source maps. Preserve the stored visible model.
  {
    MdDocument parsed = auto MdDocument.new();
    if (!parsed.load(String.new_len((const char *)source, state.source_length))) return false;
    d.source = parsed.source;
    parsed.source = (MdSource){0};
  }
  d.source.cursor = state.source_cursor;
  d.source.anchor = state.source_anchor;
  d.cursor = state.cursor; d.anchor = state.anchor; d.typing = state.typing;
  xfree(d.content.style);
  xfree(d.content.text);
  d.content.length = state.length;
  d.content.capacity = state.length + 1;
  d.content.style = xcalloc(d.content.capacity, sizeof(MdStyle));
  d.content.text = xmalloc(d.content.capacity);
  memcpy(d.content.text, text, d.content.capacity);
  get_styles(in, d, d.content.style, d.content.capacity);

  int count = get_uint(in, in.left / 86);
  int applied = get_uint(in, count);
  MdUndoState previous = state;
  for (int i = 0; i < count && in.valid; i++) {
    MdUndoState before = get_state(in, d);
    MdUndoState after = get_state(in, d);
    if ((i || !applied) &&
        (before.length != previous.length || before.source_length != previous.source_length))
      return false;
    if (i + 1 == applied &&
        (after.length != state.length || after.source_length != state.source_length))
      return false;
    previous = after;
    MdUndoRange visible = get_range(in, before.length + 1, after.length + 1);
    MdUndoRange markdown = get_range(in, before.source_length, after.source_length);
    int styles = visible.removed + visible.inserted;
    size_t tail = styles + markdown.removed + markdown.inserted;
    size_t payload = styles * sizeof(MdStyle) + tail;
    if (!in.valid || (size_t)styles * 7 + tail > in.left) return false;
    MdUndoEdit edit = MdUndoEdit.new(&d.storage);
    edit.before = before; edit.after = after;
    edit.visible = visible; edit.source = markdown;
    edit.data = xmalloc(payload ? payload : 1);
    edit.bytes = sizeof *edit + (payload ? payload : 1);
    edit.previous = d.history.last;
    if (edit.previous) edit.previous.next = edit;
    else d.history.first = edit;
    d.history.last = edit;
    d.history.count++;
    d.history.bytes += edit.bytes;
    if (i + 1 == applied) d.history.current = edit;
    get_styles(in, d, (MdStyle *)edit.data, styles);
    const unsigned char *data = take(in, tail);
    if (!data) return false;
    memcpy(edit.data + styles * sizeof(MdStyle), data, tail);
  }
  if (!in.valid || in.left) return false;
  d.history.at = applied;
  // Restore into a fresh editor. Seed the comparison buffer so draw keeps
  // the decoded document instead of treating the host text as a file load.
  size_t size = state.source_length + 1;
  editor.buffer.text = xmalloc(size);
  memcpy(editor.buffer.text, source, size);
  editor.buffer.capacity = size;
  editor.buffer.revision = d.revision;
  memcpy(host, source, size);
  editor.document.close();
  editor.document = d;
  editor.source_view = source_view;
  return true;
}
