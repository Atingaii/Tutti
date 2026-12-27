package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** What the form that connects a Bot to a channel starts with, from the fields its plugin declares. */
class BotChannelConnectionFormTest {

    private val spec = ModelJson.decodeFromString(
        BotChannelConnectionSpec.serializer(),
        """{
          "fields":[
            {"key":"domain","type":"select","default":"feishu",
             "title":{"en":"Service region","zh-CN":"服务区域"},
             "options":[
               {"value":"feishu","title":{"en":"Feishu (CN)","zh-CN":"飞书（国内）"}},
               {"value":"lark","title":{"en":"Lark (Global)","zh-CN":"Lark（国际）"}}
             ]},
            {"key":"appId","type":"string","required":true,"title":{"en":"App ID"}},
            {"key":"appSecret","type":"secret","required":true,"title":{"en":"App Secret"}}
          ],
          "ownerIdentity":"connection"
        }""",
    )

    private fun connected(vararg fields: Pair<String, String>) =
        BotChannelConnectionView(id = "bcc_12345678", botId = "b1", fields = mapOf(*fields), set = listOf("appSecret"))

    @Test
    fun `a choice starts at the plugin's default and lists what the plugin offers`() {
        val region = spec.fields.first()
        assertTrue(region.isSelect)
        assertEquals(listOf("Feishu (CN)", "Lark (Global)"), region.options.orEmpty().map { it.shownTitle("en") })
        assertEquals(listOf("飞书（国内）", "Lark（国际）"), region.options.orEmpty().map { it.shownTitle("zh-CN") })
        assertFalse(region.offers("other"))
        assertEquals(mapOf("domain" to "feishu", "appId" to "", "appSecret" to ""), spec.startingValues(null))
    }

    @Test
    fun `a connection's own values win unless the choice is gone`() {
        assertEquals(
            mapOf("domain" to "lark", "appId" to "cli_demo", "appSecret" to ""),
            spec.startingValues(connected("domain" to "lark", "appId" to "cli_demo", "appSecret" to "leaked")),
        )
        assertEquals("feishu", spec.startingValues(connected("domain" to "gone"))["domain"])
    }
}
