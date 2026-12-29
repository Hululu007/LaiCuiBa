package app.laicuiba.jar

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The two fields a csp spider's `ext` string can carry.
 *
 * The URL case is a regression test: the pattern used to require the value to
 * be bare, so it only ever matched Dart's `Map.toString()` and returned nothing
 * for a real JSON object -- which meant the fallback never ran for those
 * sources and the jar's exception was simply rethrown.
 */
class ExtJsonTest {
    @Test
    fun `reads the address out of Dart's map-to-string form`() {
        assertEquals(
            "https://raw.example.com/bili/home.json",
            ExtJson.homeUrl("{json: https://raw.example.com/bili/home.json}"),
        )
    }

    @Test
    fun `reads the address out of a strict JSON object`() {
        assertEquals(
            "https://raw.example.com/bili/home.json",
            ExtJson.homeUrl("""{"json":"https://raw.example.com/bili/home.json"}"""),
        )
    }

    @Test
    fun `keeps a query string and a hash intact`() {
        assertEquals(
            "https://cdn.example.com/home.json?sign=abc&t=1",
            ExtJson.homeUrl("""{"json": "https://cdn.example.com/home.json?sign=abc&t=1"}"""),
        )
    }

    @Test
    fun `an ext without a json field declares no document`() {
        assertEquals("", ExtJson.homeUrl(""))
        assertEquals("", ExtJson.homeUrl("{site: bilibili}"))
        // The key has to be `json`: another url in ext is not a home document.
        assertEquals("", ExtJson.homeUrl("""{"api": "https://api.example.com/v1"}"""))
    }

    @Test
    fun `reads a bare user-agent`() {
        assertEquals(
            "Mozilla/5.0",
            ExtJson.userAgent("{json: https://a.b/c.json, user-agent: Mozilla/5.0 (Linux; Android 13)}"),
        )
    }

    @Test
    fun `reads a quoted user-agent regardless of case and separators`() {
        assertEquals(
            "okhttp/4.9",
            ExtJson.userAgent("""{"json": "https://a.b/c.json", "User-Agent": "okhttp/4.9"}"""),
        )
        assertEquals(
            "okhttp/4.9",
            ExtJson.userAgent("{user_agent: okhttp/4.9}"),
        )
        assertEquals(
            "okhttp/4.9",
            ExtJson.userAgent("{USERAGENT: okhttp/4.9}"),
        )
    }

    @Test
    fun `an ext without a user-agent declares none`() {
        assertEquals("", ExtJson.userAgent("{json: https://a.b/c.json}"))
        assertEquals("", ExtJson.userAgent(""))
    }

    @Test
    fun `the two fields are read independently`() {
        val ext = """{"user-agent":"okhttp/4.9","json":"https://a.b/c.json"}"""
        assertEquals("https://a.b/c.json", ExtJson.homeUrl(ext))
        assertEquals("okhttp/4.9", ExtJson.userAgent(ext))
    }
}
