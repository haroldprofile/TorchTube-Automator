package com.torchtube.automator

import android.annotation.SuppressLint
import android.view.HapticFeedbackConstants
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.TextView
import androidx.recyclerview.widget.ItemTouchHelper
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.button.MaterialButton
import com.google.android.material.card.MaterialCardView
import com.google.android.material.color.MaterialColors

class PlaylistAdapter(
    private val sourceIconProvider: (PlaylistSource) -> Int,
    private val onStartDrag: (RecyclerView.ViewHolder) -> Unit,
    private val onTrackClick: (Int) -> Unit,
    private val onTrackRemove: (Int) -> Unit,
    private val onOrderCommitted: (fromIndex: Int, toIndex: Int, updatedTracks: List<AudioTrack>) -> Unit
) : RecyclerView.Adapter<PlaylistAdapter.TrackViewHolder>() {

    private val items = mutableListOf<AudioTrack>()
    private var playingUri: String = ""

    fun submitTracks(tracks: List<AudioTrack>, currentPlayingUri: String) {
        items.clear()
        items.addAll(tracks)
        playingUri = currentPlayingUri
        notifyDataSetChanged()
    }

    fun updatePlayingUri(currentPlayingUri: String) {
        if (playingUri == currentPlayingUri) return
        playingUri = currentPlayingUri
        notifyDataSetChanged()
    }

    fun swapItems(fromPosition: Int, toPosition: Int): Boolean {
        if (fromPosition !in items.indices || toPosition !in items.indices || fromPosition == toPosition) {
            return false
        }
        val moved = items.removeAt(fromPosition)
        items.add(toPosition, moved)
        notifyItemMoved(fromPosition, toPosition)
        return true
    }

    fun commitDragMove(initialFrom: Int, finalTo: Int) {
        notifyDataSetChanged()
        if (initialFrom != RecyclerView.NO_POSITION &&
            finalTo != RecyclerView.NO_POSITION &&
            initialFrom != finalTo
        ) {
            onOrderCommitted(initialFrom, finalTo, items.toList())
        }
    }

    override fun getItemCount(): Int = items.size

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): TrackViewHolder {
        val view = LayoutInflater.from(parent.context)
            .inflate(R.layout.item_playlist_track, parent, false)
        return TrackViewHolder(view)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onBindViewHolder(holder: TrackViewHolder, position: Int) {
        val track = items[position]
        val source = PlaylistSourceResolver.resolve(track)
        val isNowPlaying = playingUri.isNotEmpty() && playingUri == track.uri

        val ctx = holder.itemView.context
        val primaryColor = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorPrimary, 0)
        val outlineColor = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorOutline, 0)
        val normalBg = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorSurfaceVariant, 0)
        val activeBg = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorPrimaryContainer, normalBg)
        val onSurface = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorOnSurface, 0)
        val onSurfaceVariant = MaterialColors.getColor(ctx, com.google.android.material.R.attr.colorOnSurfaceVariant, 0)
        val dp = ctx.resources.displayMetrics.density

        holder.tvIndex.text = "${position + 1}"
        holder.ivSource.setImageResource(sourceIconProvider(source))
        holder.ivSource.contentDescription = source.name
        holder.tvTitle.text = track.name
        holder.tvTitle.setTextColor(if (isNowPlaying) primaryColor else onSurface)

        val sourceLabel = when (source) {
            PlaylistSource.YOUTUBE -> "YouTube"
            PlaylistSource.SPOTIFY -> "Spotify"
            PlaylistSource.TIKTOK -> "TikTok"
            PlaylistSource.DAILYMOTION -> "Dailymotion"
            PlaylistSource.FACEBOOK -> "Facebook"
            PlaylistSource.LOCAL -> "Local Audio"
        }
        holder.tvSubtitle.text = if (isNowPlaying) {
            "$sourceLabel • Now Playing"
        } else {
            "$sourceLabel • Tap to play"
        }
        holder.tvSubtitle.setTextColor(if (isNowPlaying) primaryColor else onSurfaceVariant)
        holder.tvNowPlayingBadge.visibility = if (isNowPlaying) View.VISIBLE else View.GONE

        holder.card.strokeColor = if (isNowPlaying) primaryColor else outlineColor
        holder.card.strokeWidth = ((if (isNowPlaying) 1.5f else 1f) * dp).toInt()
        holder.card.setCardBackgroundColor(if (isNowPlaying) activeBg else normalBg)

        holder.ivDragHandle.setOnTouchListener { v, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                v.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                onStartDrag(holder)
            }
            false
        }

        holder.card.setOnClickListener {
            val adapterPos = holder.adapterPosition
            if (adapterPos != RecyclerView.NO_POSITION) {
                onTrackClick(adapterPos)
            }
        }

        holder.btnRemove.setOnClickListener {
            val adapterPos = holder.adapterPosition
            if (adapterPos != RecyclerView.NO_POSITION) {
                onTrackRemove(adapterPos)
            }
        }
    }

    class TrackViewHolder(itemView: View) : RecyclerView.ViewHolder(itemView) {
        val card: MaterialCardView = itemView.findViewById(R.id.cardTrackRow)
        val ivDragHandle: ImageView = itemView.findViewById(R.id.ivDragHandle)
        val tvIndex: TextView = itemView.findViewById(R.id.tvTrackIndex)
        val ivSource: ImageView = itemView.findViewById(R.id.ivTrackSource)
        val tvTitle: TextView = itemView.findViewById(R.id.tvTrackTitle)
        val tvSubtitle: TextView = itemView.findViewById(R.id.tvTrackSubtitle)
        val tvNowPlayingBadge: TextView = itemView.findViewById(R.id.tvNowPlayingBadge)
        val btnRemove: MaterialButton = itemView.findViewById(R.id.btnRemoveTrack)
    }

    class DragCallback(private val adapter: PlaylistAdapter) : ItemTouchHelper.SimpleCallback(
        ItemTouchHelper.UP or ItemTouchHelper.DOWN,
        0
    ) {
        private var dragStartPos = RecyclerView.NO_POSITION
        private var dragLastPos = RecyclerView.NO_POSITION

        override fun isLongPressDragEnabled(): Boolean = false

        override fun onMove(
            recyclerView: RecyclerView,
            viewHolder: RecyclerView.ViewHolder,
            target: RecyclerView.ViewHolder
        ): Boolean {
            val from = viewHolder.adapterPosition
            val to = target.adapterPosition
            if (from == RecyclerView.NO_POSITION || to == RecyclerView.NO_POSITION) return false
            if (dragStartPos == RecyclerView.NO_POSITION) dragStartPos = from
            val moved = adapter.swapItems(from, to)
            if (moved) dragLastPos = to
            return moved
        }

        override fun onSwiped(viewHolder: RecyclerView.ViewHolder, direction: Int) {}

        override fun onSelectedChanged(viewHolder: RecyclerView.ViewHolder?, actionState: Int) {
            super.onSelectedChanged(viewHolder, actionState)
            if (actionState == ItemTouchHelper.ACTION_STATE_DRAG && viewHolder != null) {
                dragStartPos = viewHolder.adapterPosition
                dragLastPos = dragStartPos
                viewHolder.itemView.animate().scaleX(1.02f).scaleY(1.02f).setDuration(120).start()
                viewHolder.itemView.elevation = 8f * viewHolder.itemView.resources.displayMetrics.density
            }
        }

        override fun clearView(recyclerView: RecyclerView, viewHolder: RecyclerView.ViewHolder) {
            super.clearView(recyclerView, viewHolder)
            viewHolder.itemView.animate().scaleX(1f).scaleY(1f).setDuration(120).start()
            viewHolder.itemView.elevation = 0f
            val start = dragStartPos
            val end = dragLastPos
            dragStartPos = RecyclerView.NO_POSITION
            dragLastPos = RecyclerView.NO_POSITION
            adapter.commitDragMove(start, end)
        }
    }
}
