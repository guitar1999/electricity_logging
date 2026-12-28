if (! 'package:RPostgreSQL' %in% search()) {
    library(RPostgreSQL)
    source(paste(Sys.getenv('HOME'), '/.rconfig.R', sep=''))
}

source(paste(githome, '/electricity_logging/plotting/water_cycle_plot_style.R', sep=''))

query <- "
    WITH thresholds AS (
        SELECT PERCENTILE_CONT(ARRAY[0.05, 0.50, 0.95]) WITHIN GROUP (ORDER BY runtime) AS percentiles
        FROM water_statistics.water_cycles_view
    )
    SELECT wc.cycle_start, wc.runtime, t.percentiles[1] AS runtime_p05,
           t.percentiles[2] AS runtime_median, t.percentiles[3] AS runtime_p95
    FROM water_statistics.water_cycles_view wc, thresholds t
    WHERE wc.cycle_start >= CURRENT_TIMESTAMP - INTERVAL '7 DAYS'
    ORDER BY wc.cycle_start;"
res <- dbGetQuery(con, query)

fname <- '/tmp/water_cycle_anomalies_7_days.png'
mintime <- Sys.time() - 86400 * 7
maxtime <- Sys.time()
runtime_cap <- 10
maxruntime <- ifelse(nrow(res) > 0, max(1, res$runtime, res$runtime_p95, na.rm=TRUE), 1)
plot_maxruntime <- min(runtime_cap, ceiling(maxruntime))
vseq <- seq(0, plot_maxruntime, 1)
# Build calendar-day ticks at local midnight, including across DST changes.
plot_tz <- 'America/New_York'
tick_dates <- seq(as.Date(mintime, tz=plot_tz), as.Date(maxtime, tz=plot_tz), by='day')
hseq <- as.POSIXct(as.character(tick_dates), tz=plot_tz)
hseq <- hseq[hseq >= mintime & hseq <= maxtime]
pointcol <- ifelse(nrow(res) > 0 & res$runtime >= res$runtime_p95, cycle_red, ifelse(nrow(res) > 0 & res$runtime <= res$runtime_p05, cycle_gold, cycle_blue))

best_legend_position <- function(plot_data, xlim, ylim, line_y=NULL) {
    positions <- c('topright', 'topleft', 'bottomright', 'bottomleft')
    x_span <- as.numeric(difftime(xlim[2], xlim[1], units='secs'))
    y_span <- ylim[2] - ylim[1]
    legend_x_span <- x_span * 0.28
    legend_y_span <- y_span * 0.28
    inset_x <- x_span * 0.02
    inset_y <- y_span * 0.03

    score_position <- function(position) {
        if (grepl('right', position)) {
            xmin <- xlim[2] - inset_x - legend_x_span
            xmax <- xlim[2] - inset_x
        } else {
            xmin <- xlim[1] + inset_x
            xmax <- xlim[1] + inset_x + legend_x_span
        }
        if (grepl('top', position)) {
            ymin <- ylim[2] - inset_y - legend_y_span
            ymax <- ylim[2] - inset_y
        } else {
            ymin <- ylim[1] + inset_y
            ymax <- ylim[1] + inset_y + legend_y_span
        }

        point_score <- 0
        if (nrow(plot_data) > 0) {
            point_score <- sum(
                plot_data$cycle_start >= xmin &
                plot_data$cycle_start <= xmax &
                plot_data$plot_runtime >= ymin &
                plot_data$plot_runtime <= ymax
            )
        }

        line_score <- 0
        if (!is.null(line_y)) {
            line_score <- sum(line_y >= ymin & line_y <= ymax, na.rm=TRUE) * 2
        }
        point_score + line_score
    }

    positions[which.min(sapply(positions, score_position))]
}

cycle_plot_init(fname)
cycle_draw_panel(c(mintime, maxtime), c(0, plot_maxruntime), "Date", "Minutes", "Well Pump Runtime Anomalies - Last 7 Days")
cycle_grid_lines(h=vseq, v=hseq)
cycle_axis_time(hseq, format(hseq, '%m-%d', tz=plot_tz))
cycle_axis_y(vseq)
median_runtime <- res$runtime_median[1]
median_col <- adjustcolor(cycle_grey, alpha.f=0.55)
show_median <- is.finite(median_runtime) && median_runtime <= plot_maxruntime
if (show_median) {
    abline(h=median_runtime, col=median_col)
}
if (nrow(res) > 0) {
    if (res$runtime_p95[1] <= plot_maxruntime) {
        abline(h=res$runtime_p95[1], col=cycle_red, lty=2)
    }
    if (res$runtime_p05[1] <= plot_maxruntime) {
        abline(h=res$runtime_p05[1], col=cycle_gold, lty=2)
    }
    plot_runtime <- pmin(res$runtime, plot_maxruntime)
    point_pch <- ifelse(res$runtime > runtime_cap, 8, 19)
    points(res$cycle_start, plot_runtime, col=pointcol, pch=point_pch)
}
legend_data <- data.frame()
legend_lines <- NULL
if (nrow(res) > 0) {
    legend_data <- data.frame(cycle_start=res$cycle_start, plot_runtime=pmin(res$runtime, plot_maxruntime))
    legend_lines <- c(res$runtime_p95[1], res$runtime_p05[1], median_runtime)
    legend_lines <- legend_lines[legend_lines <= plot_maxruntime]
}
legend_position <- best_legend_position(legend_data, c(mintime, maxtime), c(0, plot_maxruntime), legend_lines)
legend(legend_position, text.col=cycle_axis,
             legend=c('Normal', '>= lifetime p95', '<= lifetime p05', '>10 min',
                      if (show_median) sprintf('Lifetime median (%.2f min)', median_runtime)),
             col=c(cycle_blue, cycle_red, cycle_gold, cycle_red, if (show_median) median_col),
             pch=c(19, 19, 19, 8, if (show_median) NA),
             lty=c(0, 0, 0, 0, if (show_median) 1), inset=0.01, bty='o', bg=cycle_panel, box.col=NA)
dev.off()

system(paste("scp", fname, paste(paste(webuser, webhost, sep="@"), paste(webpath, 'electricity2', sep="/"), sep=":"), sep=' '),ignore.stdout=TRUE,ignore.stderr=TRUE)
