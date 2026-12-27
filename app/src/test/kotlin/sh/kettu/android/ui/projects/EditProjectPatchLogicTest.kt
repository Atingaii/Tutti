package cn.sparkon.tutti.ui.projects

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.ProjectIconPickerLogic
import sh.kettu.kit.model.FieldPatch
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectIconColor
import sh.kettu.kit.model.ProjectIconName

class EditProjectPatchLogicTest {

    private val desktopImageIcon = ProjectIcon.Image(
        value = "0123456789abcdef.png",
        dataUrl = "data:image/png;base64,iVBORw0KGgo=",
    )
    private val bareImageIcon = ProjectIcon.Image(
        value = "0123456789abcdef.png",
        dataUrl = null,
    )

    @Test
    fun `editing name, folders, or ignored repos leaves desktop image icon FieldPatch Unchanged`() {
        assertTrue(
            EditProjectPatchLogic.hasChanges(
                initialName = "",
                draftName = "Renamed",
                initialIcon = desktopImageIcon,
                draftIcon = desktopImageIcon,
                iconEdited = false,
                initialFolders = listOf("/work/app"),
                draftFolders = listOf("/work/app", "/work/shared"),
                initialIgnored = emptyList(),
                draftIgnored = listOf("packages/legacy"),
            ),
        )

        val patch = EditProjectPatchLogic.buildPatch(
            initialIcon = desktopImageIcon,
            draftIcon = desktopImageIcon,
            iconEdited = false,
            draftName = "  Renamed  ",
            draftFolders = listOf("/work/app", "/work/shared"),
            initialIgnored = emptyList(),
            draftIgnored = listOf("packages/legacy"),
        )
        assertEquals(FieldPatch.Set("Renamed"), patch.name)
        assertEquals(listOf("/work/app", "/work/shared"), patch.folders)
        assertEquals(FieldPatch.Unchanged, patch.icon)
        assertEquals(listOf("packages/legacy"), patch.ignoreRepositories)

        // Even when dataUrl was absent or hydrated concurrently while iconEdited is false, icon stays Unchanged.
        val concurrentPatch = EditProjectPatchLogic.buildPatch(
            initialIcon = desktopImageIcon,
            draftIcon = bareImageIcon,
            iconEdited = false,
            draftName = "",
            draftFolders = listOf("/work/app"),
            initialIgnored = emptyList(),
            draftIgnored = emptyList(),
        )
        assertEquals(FieldPatch.Set(null), concurrentPatch.name)
        assertEquals(FieldPatch.Unchanged, concurrentPatch.icon)
        assertNull(concurrentPatch.ignoreRepositories)
    }

    @Test
    fun `explicitly clearing or switching a desktop image icon emits FieldPatch Set`() {
        // Explicit clear (Reset to default) sends FieldPatch.Set(null).
        assertTrue(
            EditProjectPatchLogic.hasChanges(
                initialName = "",
                draftName = "",
                initialIcon = desktopImageIcon,
                draftIcon = null,
                iconEdited = true,
                initialFolders = listOf("/work/app"),
                draftFolders = listOf("/work/app"),
                initialIgnored = emptyList(),
                draftIgnored = emptyList(),
            ),
        )
        val clearPatch = EditProjectPatchLogic.buildPatch(
            initialIcon = desktopImageIcon,
            draftIcon = null,
            iconEdited = true,
            draftName = "",
            draftFolders = listOf("/work/app"),
            initialIgnored = emptyList(),
            draftIgnored = emptyList(),
        )
        assertEquals(FieldPatch.Set(null), clearPatch.icon)

        // Switching to a built-in icon sends FieldPatch.Set(Icon).
        val nextIcon = ProjectIcon.Icon(ProjectIconName.Rocket, ProjectIconColor.Blue)
        val switchIconPatch = EditProjectPatchLogic.buildPatch(
            initialIcon = desktopImageIcon,
            draftIcon = nextIcon,
            iconEdited = true,
            draftName = "",
            draftFolders = listOf("/work/app"),
            initialIgnored = emptyList(),
            draftIgnored = emptyList(),
        )
        assertEquals(FieldPatch.Set(nextIcon), switchIconPatch.icon)

        // Switching to an emoji sends FieldPatch.Set(Emoji).
        val nextEmoji = ProjectIcon.Emoji("🚀")
        val switchEmojiPatch = EditProjectPatchLogic.buildPatch(
            initialIcon = desktopImageIcon,
            draftIcon = nextEmoji,
            iconEdited = true,
            draftName = "",
            draftFolders = listOf("/work/app"),
            initialIgnored = emptyList(),
            draftIgnored = emptyList(),
        )
        assertEquals(FieldPatch.Set(nextEmoji), switchEmojiPatch.icon)
    }

    @Test
    fun `reverting draft icon back to original normalized icon emits FieldPatch Unchanged`() {
        val original = ProjectIcon.Icon(ProjectIconName.Code, ProjectIconColor.Green)
        val reverted = ProjectIcon.Icon(ProjectIconName.Code, ProjectIconColor.Green)

        assertFalse(
            EditProjectPatchLogic.hasChanges(
                initialName = "App",
                draftName = "App",
                initialIcon = original,
                draftIcon = reverted,
                iconEdited = true,
                initialFolders = listOf("/work/app"),
                draftFolders = listOf("/work/app"),
                initialIgnored = emptyList(),
                draftIgnored = emptyList(),
            ),
        )
        val patch = EditProjectPatchLogic.buildPatch(
            initialIcon = original,
            draftIcon = reverted,
            iconEdited = true,
            draftName = "App",
            draftFolders = listOf("/work/app"),
            initialIgnored = emptyList(),
            draftIgnored = emptyList(),
        )
        assertEquals(FieldPatch.Unchanged, patch.icon)

        // Verify picker helpers handle ProjectIcon.Image cleanly.
        assertFalse(ProjectIconPickerLogic.hasChanges(desktopImageIcon, desktopImageIcon))
        assertTrue(ProjectIconPickerLogic.hasChanges(desktopImageIcon, null))
        assertTrue(ProjectIconPickerLogic.hasChanges(desktopImageIcon, original))
        assertEquals(
            ProjectIcon.Icon(ProjectIconName.Folder, ProjectIconColor.Purple),
            ProjectIconPickerLogic.pickColor(desktopImageIcon, ProjectIconColor.Purple),
        )
    }
}
