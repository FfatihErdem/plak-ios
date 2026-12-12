/* Copyright (C) 2026 Kingkor Roy Tirtho and Spotube Contributors
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */
package org.spotube.spotube.modules.library.album

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import org.spotube.millennium.composables.MillenniumAlertDialog
import org.spotube.millennium.composables.MillenniumButton
import org.spotube.millennium.composables.MillenniumButtonStyle
import org.spotube.spotube.core.ui.component.AdaptiveMenuItem
import org.spotube.spotube.modules.shell.LocalAppSnackbarHostState
import org.spotube.spotube.resources.iconsax.Iconsax
import org.spotube.spotube.resources.iconsax.IconsaxTrash
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.composeunstyled.Text
import org.spotube.spotube.core.ui.component.AlbumCard
import org.spotube.spotube.core.ui.component.ErrorDisplay
import org.spotube.spotube.core.ui.component.LocalAlbumCard
import org.spotube.spotube.core.ui.component.cards.PlayableCard
import org.spotube.spotube.modules.library.LibraryMediaCollection
import org.spotube.spotube.modules.library.LibraryOnlineHint
import org.spotube.spotube.modules.library.LibrarySourceFilter
import org.spotube.spotube.modules.library.LibraryViewMode
import org.jetbrains.compose.resources.stringResource
import org.koin.compose.viewmodel.koinViewModel
import spotube.composeapp.generated.resources.*

@Composable
fun LibraryAlbumsScreen(
    modifier: Modifier = Modifier,
    viewMode: LibraryViewMode = LibraryViewMode.Grid,
    viewModel: LibraryAlbumsViewModel = koinViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val removal by viewModel.removal.collectAsStateWithLifecycle()
    val snackbar = LocalAppSnackbarHostState.current
    LaunchedEffect(viewModel, snackbar) {
        viewModel.toastMessages.collect { snackbar?.showSnackbar(it) }
    }
    removal?.let { album ->
        MillenniumAlertDialog(
            visible = true,
            onDismissRequest = { viewModel.requestRemoval(null) },
            title = { Text(stringResource(Res.string.library_playlist_remove)) },
            description = { Text(stringResource(Res.string.library_playlist_remove_message, album.title)) }
        ) {
            MillenniumButton(onClick = { viewModel.requestRemoval(null) }, style = MillenniumButtonStyle.Secondary) {
                Text(stringResource(Res.string.common_cancel))
            }
            MillenniumButton(onClick = viewModel::confirmRemoval, style = MillenniumButtonStyle.Danger) {
                Text(stringResource(Res.string.library_playlist_remove))
            }
        }
    }
    when (val current = state) {
        is LibraryAlbumsState.Error -> Box(
            modifier.fillMaxSize(),
            contentAlignment = Alignment.Center
        ) {
            ErrorDisplay(errorMessage = current.message, onRetry = viewModel::refresh)
        }

        else -> {
            val data = current as? LibraryAlbumsState.Data
            Column(modifier.fillMaxSize()) {
                if (data != null && !data.onlineAvailable) {
                    LibraryOnlineHint(
                        stringResource(Res.string.library_online_hint_albums),
                        Modifier.padding(bottom = 8.dp)
                    )
                }
                if (data != null && data.items.isEmpty() && current !is LibraryAlbumsState.Data.LoadingMore) {
                    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        Text(
                            if (data.query.isNotBlank()) stringResource(
                                Res.string.library_albums_no_results,
                                data.query
                            )
                            else stringResource(
                                if (data.sourceFilter == LibrarySourceFilter.Local)
                                    Res.string.library_albums_empty_local
                                else Res.string.library_albums_empty
                            )
                        )
                    }
                } else LibraryMediaCollection<LibraryAlbumEntry>(
                    items = data?.items.orEmpty(), itemKey = { it.id }, viewMode = viewMode,
                    loading = current is LibraryAlbumsState.Loading,
                    loadingMore = current is LibraryAlbumsState.Data.LoadingMore,
                    onViewportChanged = viewModel::onItemsVisible,
                    itemContent = { item, list ->
                        when (item) {
                            is LibraryAlbumEntry.Online -> AlbumCard(
                                item.album,
                                Modifier.fillMaxWidth(),
                                removalAction = AdaptiveMenuItem(
                                    icon = Iconsax.IconsaxTrash,
                                    label = stringResource(Res.string.library_playlist_remove),
                                    onClick = { viewModel.requestRemoval(item) }
                                ),
                                listMode = list
                            )

                            is LibraryAlbumEntry.Local -> LocalAlbumCard(
                                item.album,
                                Modifier.fillMaxWidth(),
                                listMode = list
                            )
                        }
                    },
                    skeleton = { list ->
                        PlayableCard(
                            stringResource(Res.string.media_preview_title),
                            stringResource(Res.string.media_preview_subtitle),
                            modifier = Modifier.fillMaxWidth(),
                            listMode = list
                        )
                    },
                    modifier = Modifier.weight(1f)
                )
            }
        }
    }
}
