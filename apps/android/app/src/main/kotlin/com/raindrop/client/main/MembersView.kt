package com.raindrop.client.main

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.R
import com.raindrop.client.core.ServerModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.PresentAvatar
import com.raindrop.client.pages.PageButtonView
import uniffi.raindrop_app.MemberList
import uniffi.raindrop_app.MemberRow

/** Everybody on the server, those who are there first. */
@Composable
fun MembersView(server: ServerModel, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    Box(modifier.fillMaxHeight().background(LocalColors.current.sidebar)) {
        when (val list = server.members.value) {
            MemberList.Waiting -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
            is MemberList.Failed -> Column(Modifier.fillMaxSize().padding(Gap.l), Arrangement.Center) {
                Text(list.text, color = scheme.error, style = type.bodySmall)
                PageButtonView(list.button, false) { server.view.press(list.button.id) }
            }
            is MemberList.Members -> LazyColumn(Modifier.fillMaxSize().padding(bottom = Gap.m)) {
                for (group in list.groups) {
                    item("group ${group.title}") {
                        Row(
                            Modifier.padding(start = Gap.l, top = Gap.l, end = Gap.l, bottom = 6.dp)
                                .semantics(mergeDescendants = true) { heading() },
                            Arrangement.spacedBy(6.dp),
                        ) {
                            val bold = type.labelMedium.copy(fontWeight = FontWeight.Bold)
                            Text(group.title, color = scheme.onSurfaceVariant, style = bold)
                            Text("${group.count}", color = scheme.onSurfaceVariant, style = type.labelMedium)
                        }
                    }
                    items(group.members, { it.id }) { MemberLine(it) { server.view.openMember(it.id) } }
                }
            }
        }
    }
}

@Composable
private fun MemberLine(member: MemberRow, open: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val presence = stringResource(if (member.isOnline) R.string.online else R.string.offline)
    Row(
        Modifier.padding(horizontal = Gap.s).fillMaxWidth().clip(Corner.control).clickable(onClick = open)
            .semantics { stateDescription = presence }
            .heightIn(min = 48.dp).padding(horizontal = Gap.s),
        Arrangement.spacedBy(10.dp),
        Alignment.CenterVertically,
    ) {
        PresentAvatar(member.avatar, member.isOnline)
        val color = if (member.isOnline) scheme.onSurface else scheme.onSurfaceVariant
        Text(
            member.name, Modifier.weight(1f), color, overflow = TextOverflow.Ellipsis, maxLines = 1,
            style = type.labelLarge,
        )
        if (member.isYou) Text(stringResource(R.string.you), color = scheme.onSurfaceVariant, style = type.labelSmall)
    }
}
