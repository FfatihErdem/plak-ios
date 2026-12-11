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

import io.github.reactivecircus.cache4k.Cache
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.datetime.LocalDate
import kotlinx.datetime.TimeZone
import kotlinx.datetime.todayIn
import kotlin.time.Clock

internal fun localToday() = Clock.System.todayIn(TimeZone.currentSystemDefault())

/** Detach pending loads along with the previous day's entries. */
internal class DailyCache<K : Any, V : Any>(private val today: () -> LocalDate = ::localToday) {
    private fun fresh(day: LocalDate) = day to Cache.Builder<K, V>().build()
    private val current = MutableStateFlow(fresh(today()))

    suspend fun get(key: K, loader: suspend () -> V): V {
        while (true) {
            val snapshot = current.value
            val day = today()
            if (snapshot.first == day) return snapshot.second.get(key) { loader() }
            current.compareAndSet(snapshot, fresh(day))
        }
    }

    fun invalidateAll() {
        current.value = fresh(today())
    }
}
