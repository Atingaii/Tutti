package android.view.inputmethod;

import android.view.KeyEvent;

/** Forward actual IME calls to the test editor. Leave unsupported Android calls unimplemented. */
public abstract class InputConnectionWrapper implements InputConnection {
    private final InputConnection target;

    public InputConnectionWrapper(InputConnection target, boolean mutable) {
        if (mutable) throw new UnsupportedOperationException("Mutable IME target");
        this.target = target;
    }

    @Override public boolean commitText(CharSequence text, int position) {
        return target.commitText(text, position);
    }

    @Override public boolean performEditorAction(int action) {
        return target.performEditorAction(action);
    }

    @Override public boolean sendKeyEvent(KeyEvent event) {
        return target.sendKeyEvent(event);
    }
}
