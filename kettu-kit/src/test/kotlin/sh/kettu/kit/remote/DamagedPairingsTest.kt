package sh.kettu.kit.remote

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.core.KettuJson
import java.io.File
import java.io.IOException
import java.util.Base64

/** The file of paired computers with a damaged entry, damaged as a whole, and out of reach for a while. */
class DamagedPairingsTest {
    @TempDir
    lateinit var folder: File
    private lateinit var file: File

    private val desk = KnownHost(name = "desk-linux", publicKey = ByteArray(32) { 0x11 }, platform = "linux")
    private val attic = KnownHost(name = "attic-pc", publicKey = ByteArray(32) { 0x22 }, platform = "win32")
    private val travel = KnownHost(name = "travel-mac", publicKey = ByteArray(32) { 0x33 }, platform = "darwin")

    private val deskEntry = KettuJson.encodeToString(KnownHost.serializer(), desk)

    /** `attic-pc` with a port that is no number, and a field no version of the app knows. */
    private val damagedAttic = """{"name":"attic-pc","publicKey":"${Base64.getEncoder().encodeToString(attic.publicKey)}",""" +
        """"addresses":[{"host":"192.0.2.7","port":"front door"}],"shelf":[1,2]}"""

    @BeforeEach
    fun setUp() {
        file = File(folder, "known_hosts.json")
    }

    private fun write(vararg entries: String) = file.writeText("""{"version":1,"hosts":[${entries.joinToString(",")}]}""")

    private fun names(store: KnownHostStore = KnownHostStore(file)) = store.hosts.map { it.name }

    private fun otherFiles() = folder.listFiles().orEmpty().filter { it != file }

    @Test
    fun `a damaged entry hides no other computer`() {
        for (order in listOf(arrayOf(damagedAttic, deskEntry), arrayOf(deskEntry, damagedAttic))) {
            write(*order)
            val store = KnownHostStore(file)
            assertEquals(listOf("desk-linux"), names(store))
            assertEquals(PairingsReadout(opened = true, damaged = 1), store.readout.value)
        }
    }

    @Test
    fun `a damaged entry stays in the file word for word whatever is done to the others`() {
        write(damagedAttic, deskEntry)
        val store = KnownHostStore(file)
        store.setDisplayName(desk.id, "Desk")
        assertTrue(damagedAttic in file.readText())
        store.save(travel)
        assertTrue(damagedAttic in file.readText())
        store.remove(desk.id)
        store.removeAccount("nobody")
        assertTrue(damagedAttic in file.readText())
        assertEquals(listOf("travel-mac"), names())
    }

    @Test
    fun `pairing the computer again puts it in the place of its damaged entry`() {
        write(damagedAttic, deskEntry)
        val store = KnownHostStore(file)
        store.save(attic)
        assertTrue(store.readout.value.complete)
        assertEquals(listOf("attic-pc", "desk-linux"), names())
        assertFalse("front door" in file.readText())
    }

    @Test
    fun `an entry that names no computer goes only when it is discarded`() {
        write("17", deskEntry, "{}")
        val store = KnownHostStore(file)
        assertEquals(2, store.readout.value.damaged)
        store.save(attic)
        assertEquals(2, store.readout.value.damaged)
        store.discardDamaged()
        assertTrue(store.readout.value.complete)
        assertEquals(listOf("desk-linux", "attic-pc"), names())
    }

    @Test
    fun `damaged entries are still reported when discarding them cannot be written`() {
        write(damagedAttic, deskEntry)
        val store = KnownHostStore(file)
        // A folder in the way of the file the store writes first.
        File(folder, "known_hosts.json.tmp").mkdir()
        assertThrows(IOException::class.java) { store.discardDamaged() }
        assertEquals(1, store.readout.value.damaged)
        assertTrue(damagedAttic in file.readText())
    }

    @Test
    fun `a file cut short is copied once and never written over`() {
        write(deskEntry, damagedAttic)
        val whole = file.readText()
        val half = whole.take(whole.length - 30)
        file.writeText(half)

        val store = KnownHostStore(file)
        assertFalse(store.readout.value.opened)
        assertEquals(half, store.readout.value.copy?.readText())
        assertThrows(PairingsNotOpenedException::class.java) { store.save(desk.copy(name = "desk-2")) }
        assertThrows(PairingsNotOpenedException::class.java) { store.save(travel) }
        assertThrows(PairingsNotOpenedException::class.java) { store.discardDamaged() }
        KnownHostStore(file)
        assertEquals(half, file.readText())
        assertEquals(listOf("known_hosts.damaged-1.json"), otherFiles().map { it.name })

        // Damaged in another way: the first copy is not given up for it.
        file.writeText("no pairings here")
        assertEquals("known_hosts.damaged-2.json", KnownHostStore(file).readout.value.copy?.name)
        assertEquals(half, File(folder, "known_hosts.damaged-1.json").readText())

        file.writeText(whole)
        assertTrue(store.open())
        assertEquals(listOf("desk-linux"), names(store))
    }

    @Test
    fun `a file out of reach at first is read before the next change`() {
        write(deskEntry)
        assertTrue(file.setReadable(false))
        val store = KnownHostStore(file)
        assertEquals(PairingsReadout(opened = false), store.readout.value)
        assertThrows(PairingsNotOpenedException::class.java) { store.save(travel) }
        assertEquals(emptyList<File>(), otherFiles())

        assertTrue(file.setReadable(true))
        store.save(travel)
        store.save(desk.copy(name = "desk-2"))
        assertEquals(listOf("desk-2", "travel-mac"), names())
    }

    @Test
    fun `a file damaged as a whole can be given up once there is a copy`() {
        file.writeText("no pairings here")
        val store = KnownHostStore(file)
        assertTrue(store.readout.value.canStartOver)

        store.startOver()
        assertEquals(PairingsReadout(opened = true), store.readout.value)
        assertEquals("no pairings here", File(folder, "known_hosts.damaged-1.json").readText())
        store.save(travel)
        assertEquals(listOf("travel-mac"), names())
    }

    @Test
    fun `a damaged file is not given up without a copy`() {
        file.writeText("no pairings here")
        // Folders in the way of the file every copy is written to first.
        val inTheWay = File(folder, "known_hosts.damaged-1.json.tmp")
        assertTrue(inTheWay.mkdir())
        val store = KnownHostStore(file)
        assertTrue(store.readout.value.fileDamaged)
        assertFalse(store.readout.value.canStartOver)
        assertFalse(store.readout.value.copyProblem.isNullOrBlank())
        assertThrows(PairingsNotOpenedException::class.java) { store.startOver() }
        assertEquals("no pairings here", file.readText())

        // Trying again makes the copy when it can.
        assertTrue(inTheWay.delete())
        assertFalse(store.open())
        assertTrue(store.readout.value.canStartOver)
        assertEquals(null, store.readout.value.copyProblem)
    }

    @Test
    fun `starting over keeps computers that can be read by then`() {
        write(deskEntry)
        val whole = file.readText()
        file.writeText(whole.dropLast(5))
        val store = KnownHostStore(file)
        file.writeText(whole)
        store.startOver()
        assertEquals(whole, file.readText())
        assertEquals(listOf("desk-linux"), names(store))
    }

    @Test
    fun `a file out of reach or with one damaged entry is not given up`() {
        write(deskEntry, damagedAttic)
        val whole = file.readText()
        assertFalse(KnownHostStore(file).readout.value.canStartOver)

        assertTrue(file.setReadable(false))
        val store = KnownHostStore(file)
        assertFalse(store.readout.value.fileDamaged)
        assertFalse(store.readout.value.canStartOver)
        assertEquals(null, store.readout.value.copyProblem)
        assertThrows(PairingsNotOpenedException::class.java) { store.startOver() }
        assertTrue(file.setReadable(true))
        assertEquals(whole, file.readText())
        assertTrue(store.open())
        assertEquals(listOf("desk-linux"), names(store))
    }

    @Test
    fun `no file is an empty list`() {
        val store = KnownHostStore(file)
        assertTrue(store.readout.value.complete)
        store.save(desk)
        assertEquals(listOf("desk-linux"), names())
    }

    @Test
    fun `a computer is not asked for a pairing that cannot be stored`() = runBlocking {
        file.writeText("no pairings here")
        var asked = 0
        val key = NoiseKeyPair.generate()
        val pairing = AccountPairing(
            host = AccountHost(relayId = "relay-7", publicKey = travel.publicKey, name = travel.name, platform = "darwin", relays = emptyList()),
            device = PairingDevice("Test phone", "Phone"),
            client = ClientInfo(version = "0.0.1", platform = "android"),
            deviceKey = { key },
            store = KnownHostStore(file),
            connect = {
                asked += 1
                throw IOException("no computer in this test")
            },
        )
        val end = withTimeout(5_000) { pairing.steps().first { it is AccountPairing.Step.Failed } }
        assertEquals(AccountPairing.Step.Failed(AccountPairingFailure.STORAGE), end)
        assertEquals(0, asked)
    }
}
