typedef struct MdQueuedInput {
  cui_input_event event;
  size_t text_offset;
} MdQueuedInput;

typedef struct MdInput {
  Ui ui;
  Block events, text;
  bool (*needs_reconcile)(void *);
  void (*after_frame)(Ui, void *);
  Symbol capture_cause;
  List capture_detail;
} *MdInput;

$cleanup.by(MdInput, close);

MdInput MdInput.new(Ui ui) {
  MdInput input = xcalloc(1, sizeof *input);
  input.ui = ui;
  input.events = Block.new(sizeof(MdQueuedInput));
  input.text = Block.new(1);
  ui.set_input_hook(capture_input, input);
  return input;
}

// Stop CUI from calling the hook before releasing its state.
void MdInput.close(MdInput input) {
  if (!input) return;
  input.ui.set_input_hook(NULL, NULL);
  input.events.free();
  input.text.free();
  xfree(input);
}

// Each event sees the completed UI state produced by its predecessor.
void MdInput.draw(MdInput input, void (*draw)(Ui, void *),
                  bool (*route)(Ui, void *, const cui_input_event *),
                  void *state) {
  defer input.events.clear();
  defer input.text.clear();
  if (input.capture_cause) {
    Symbol cause = input.capture_cause;
    List detail = input.capture_detail;
    input.capture_cause = 0;
    input.capture_detail = NULL;
    Error.raise(cause, detail);
  }
  Ui ui = input.ui;
  ui.set_input_hook(NULL, NULL);
  defer ui.set_input_hook(capture_input, input);
  if (!input.events.length) {
    finish_frame(input, draw, state);
    return;
  }
  MdQueuedInput *events = input.events.bytes;
  for (size_t i = 0; i < input.events.length; i++) {
    if (i) ui.begin_frame(0);
    cui_input_event event = events[i].event;
    if (event.kind == CUI_INPUT_TEXT)
      event.text = (char *)input.text.bytes + events[i].text_offset;
    switch (event.kind) {
      case CUI_INPUT_KEY: case CUI_INPUT_TEXT: case CUI_INPUT_FOCUS:
        ui.dispatch_input(&event, route, state);
        break;
      default:
        if (!route || !route(ui, state, &event)) replay_pointer(ui, &event);
        break;
    }
    finish_frame(input, draw, state);
    if (input.needs_reconcile && input.needs_reconcile(state)) {
      ui.begin_frame(0);
      finish_frame(input, draw, state);
    }
  }
}

// The event is borrowed. Store text by offset because the block can grow.
void MdInput.capture(MdInput input, const cui_input_event *event) {
  MdQueuedInput copy = { .event = *event };
  if (event.kind == CUI_INPUT_TEXT) {
    copy.text_offset = input.text.length;
    input.text.append(event.text, strlen(event.text) + 1);
    copy.event.text = NULL;
  }
  input.events.push(&copy);
}

static bool capture_input(Ui ui, const cui_input_event *event, void *user) {
  (void)ui;
  MdInput input = user;
  if (input.capture_cause) return true;
  try input.capture(event);
  catch %(?cause *detail): {
    input.capture_cause = cause;
    input.capture_detail = Error.snapshot(detail);
  }
  return true;
}

static void replay_pointer(Ui ui, const cui_input_event *event) {
  switch (event.kind) {
    case CUI_INPUT_MOUSE_MOVE:
      ui.input_mouse_move(event.position.x, event.position.y); break;
    case CUI_INPUT_MOUSE_BUTTON:
      ui.input_mouse_button(event.button, event.down); break;
    case CUI_INPUT_MOUSE_LEAVE: ui.input_mouse_leave(); break;
    case CUI_INPUT_SCROLL:
      ui.input_scroll(event.delta.x, event.delta.y); break;
    default: break;
  }
}

static void finish_frame(MdInput input, void (*draw)(Ui, void *),
                         void *state) {
  draw(input.ui, state);
  input.ui.end_frame();
  if (input.after_frame) input.after_frame(input.ui, state);
}
