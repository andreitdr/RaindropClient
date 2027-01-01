package com.raindrop.client.pages

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.raindrop.client.core.ScreenModel
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import com.raindrop.client.look.LocalColors
import com.raindrop.client.look.place
import com.raindrop.client.look.symbol
import uniffi.raindrop_app.PageNav
import uniffi.raindrop_app.PageNavEntry
import uniffi.raindrop_app.PageRow
import uniffi.raindrop_app.PageSection

/** Sections to scroll through, each a card, and beside them the list they are chosen from where there is room. */
@Composable
fun SettingsView(screen: ScreenModel, modifier: Modifier = Modifier) {
    val page = screen.page
    val nav = page.nav
    Row(modifier.fillMaxSize().imePadding()) {
        nav?.let { SettingsNav(it, screen::press) }
        // Another page starts at its top.
        key(nav?.heading) {
            val beside = Modifier.padding(end = Gap.s, bottom = Gap.s).clip(Corner.sheet).background(LocalColors.current.chat)
            Column(
                (if (nav == null) Modifier else beside).fillMaxHeight().weight(1f)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = Gap.l, vertical = if (nav == null) Gap.s else Gap.xl),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Column(Modifier.widthIn(max = 720.dp).fillMaxWidth(), Arrangement.spacedBy(Gap.l)) {
                    nav?.let {
                        val title = MaterialTheme.typography.headlineSmall.place
                        Text(it.heading, Modifier.padding(start = Gap.xs).semantics { heading() }, style = title)
                    }
                    for (section in page.sections) SettingsSection(section, screen)
                }
            }
        }
    }
}

@Composable
private fun SettingsNav(nav: PageNav, press: (String) -> Unit) {
    val type = MaterialTheme.typography
    Column(Modifier.width(240.dp).fillMaxHeight().verticalScroll(rememberScrollState()).padding(Gap.s)) {
        for (group in nav.groups) {
            val around = Modifier.padding(start = Gap.m, top = Gap.l, end = Gap.m, bottom = 6.dp)
            Text(group.heading, around.semantics { heading() }, style = type.titleSmall)
            for (entry in group.entries) key(entry.id) { NavEntryView(entry) { press(entry.id) } }
            group.nothing?.takeIf { group.entries.isEmpty() }?.let {
                val muted = MaterialTheme.colorScheme.onSurfaceVariant
                Text(it, Modifier.padding(horizontal = Gap.m, vertical = Gap.s), muted, style = type.bodySmall)
            }
        }
    }
}

@Composable
private fun NavEntryView(entry: PageNavEntry, press: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Row(
        Modifier.fillMaxWidth().clip(Corner.control)
            .background(if (entry.chosen) LocalColors.current.chat else Color.Transparent)
            .selectable(entry.chosen, role = Role.Tab, onClick = press)
            .heightIn(min = 48.dp)
            .padding(horizontal = Gap.m),
        Arrangement.spacedBy(Gap.m),
        Alignment.CenterVertically,
    ) {
        Icon(painterResource(entry.icon.symbol), null, Modifier.size(20.dp), scheme.onSurfaceVariant)
        val color = if (entry.chosen) scheme.onSurface else scheme.onSurfaceVariant
        Text(entry.label, color = color, overflow = TextOverflow.Ellipsis, maxLines = 1)
    }
}

@Composable
private fun SettingsSection(section: PageSection, screen: ScreenModel) {
    Column(verticalArrangement = Arrangement.spacedBy(Gap.s)) {
        section.heading?.let {
            val style = MaterialTheme.typography.titleSmall
            Text(it, Modifier.padding(start = Gap.xs).semantics { heading() }, style = style)
        }
        val themes = section.rows.firstOrNull() as? PageRow.Themes
        if (themes != null) {
            ThemesView(themes.themes, screen::press)
            val place = Modifier.align(Alignment.End)
            PageButtonView(themes.button, screen.page.busy, place) { screen.press(themes.button.id) }
        } else {
            Surface(Modifier.fillMaxWidth(), Corner.card, LocalColors.current.raised) {
                Column {
                    section.rows.EachKeyed { index, row ->
                        if (index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                        val isNotice = row is PageRow.Notice
                        val ground = if (isNotice) MaterialTheme.colorScheme.tertiaryContainer else Color.Transparent
                        PageRowView(
                            row,
                            screen,
                            modifier = Modifier.background(ground, RectangleShape),
                            inside = Modifier.heightIn(min = 56.dp).padding(horizontal = Gap.l, vertical = Gap.m),
                        )
                    }
                }
            }
        }
    }
}

/** The line around a card: stronger when it is the one that was chosen. */
@Composable
internal fun edge(isChosen: Boolean): BorderStroke {
    val scheme = MaterialTheme.colorScheme
    return if (isChosen) BorderStroke(2.dp, scheme.primary) else BorderStroke(1.dp, scheme.outlineVariant)
}
