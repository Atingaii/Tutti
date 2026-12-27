package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.descriptors.nullable
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put

/** What a session's agent runs in the background, as a summary's `stillRunning` counts it. */
data class StillRunning(
    val commands: Int = 0,
    val subagents: Int = 0,
    val monitors: Int = 0,
    val workflows: Int = 0,
    /** Timers and recurring wake-ups. */
    val scheduled: Int = 0,
    /** Work goes on that the agent does not list. */
    val unnamed: Boolean = false,
) {
    /** The tasks that end by themselves. Scheduled wake-ups are left out, as a recurring one never ends. */
    val taskCount: Int get() = commands + subagents + monitors + workflows

    val isActive: Boolean get() = taskCount > 0 || scheduled > 0 || unnamed
}

/** An explicit null means that nothing runs, unlike a missing field, which an older host leaves out. */
internal object StillRunningSerializer : KSerializer<StillRunning?> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("StillRunning").nullable

    override fun serialize(encoder: Encoder, value: StillRunning?) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("StillRunning only supports JSON encoding")
        val still = value ?: StillRunning()
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("commands", still.commands)
                put("subagents", still.subagents)
                put("monitors", still.monitors)
                put("workflows", still.workflows)
                put("scheduled", still.scheduled)
                put("unnamed", still.unnamed)
            },
        )
    }

    override fun deserialize(decoder: Decoder): StillRunning {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("StillRunning only supports JSON decoding")
        val json = jsonDecoder.decodeJsonElement() as? JsonObject ?: return StillRunning()
        fun count(key: String): Int =
            ((json[key] as? JsonPrimitive)?.doubleOrNull ?: 0.0).coerceIn(0.0, 1_000_000.0).toInt()
        return StillRunning(
            commands = count("commands"),
            subagents = count("subagents"),
            monitors = count("monitors"),
            workflows = count("workflows"),
            scheduled = count("scheduled"),
            unnamed = (json["unnamed"] as? JsonPrimitive)?.booleanOrNull == true,
        )
    }
}

/** Whether a session works, waits on what it left running in the background, or has ended. */
sealed interface SessionWork {
    /** The agent is at work or asks for something. */
    data object Running : SessionWork

    /** The agent replied and work it started goes on; [tasks] is null when the host cannot count it. */
    data class Background(val tasks: Int?) : SessionWork

    data object Ended : SessionWork
}

/**
 * Whether a session works, waits on background tasks or has ended. A host that says nothing about
 * background work ([stillRunning] is null) leaves only its status to go by.
 */
fun sessionWork(
    status: SessionStatus,
    waitsOnBackground: Boolean,
    stillRunning: StillRunning?,
    attention: SessionAttention,
    lastTurn: LastTurn?,
): SessionWork {
    if (stillRunning == null) return if (status.isRunning) SessionWork.Running else SessionWork.Ended
    // Some agents keep the turn open while they wait on their tasks.
    val holdsTurn = status == SessionStatus.RUNNING && waitsOnBackground
    if (status.isRunning && !holdsTurn) return SessionWork.Running
    val failed = status == SessionStatus.FAILED || attention == SessionAttention.ERROR ||
        lastTurn?.reason == LastTurn.Reason.FAILED || lastTurn?.reason == LastTurn.Reason.LIMIT
    if (failed) return SessionWork.Ended
    if (stillRunning.taskCount > 0) return SessionWork.Background(stillRunning.taskCount)
    if (!holdsTurn) return SessionWork.Ended
    if (stillRunning.unnamed) return SessionWork.Background(null)
    // With nothing left to wait for the open turn goes on; only a wake-up set for later ends it here.
    return if (stillRunning.isActive) SessionWork.Ended else SessionWork.Running
}

val SessionSummary.work: SessionWork
    get() = sessionWork(status, waitsOnBackground, stillRunning, attention, lastTurn)

/** Replied, or keeping its turn open, while background tasks go on. */
val SessionSummary.waitsForTasks: Boolean get() = work is SessionWork.Background
