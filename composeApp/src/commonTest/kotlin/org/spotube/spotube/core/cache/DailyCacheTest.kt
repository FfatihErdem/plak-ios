/*
 * Copyright (C) 2026 Kingkor Roy Tirtho and Spotube Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

package org.spotube.spotube.core.cache

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.datetime.LocalDate
import kotlin.test.Test
import kotlin.test.assertEquals

class DailyCacheTest {
    @Test
    fun yesterdayResponseCannotReplaceTodaysPlaylist() = runTest {
        var date = LocalDate(2026, 12, 11)
        val cache = DailyCache<String, String> { date }
        val started = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        val yesterday = async {
            cache.get("mix") {
                started.complete(Unit)
                finish.await()
                "old"
            }
        }
        started.await()
        date = LocalDate(2026, 12, 12)
        assertEquals("new", cache.get("mix") { "new" })
        finish.complete(Unit)
        assertEquals("old", yesterday.await())
        assertEquals("new", cache.get("mix") { error("unexpected reload") })
    }
}
