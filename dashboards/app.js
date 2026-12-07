const find = (id) => document.getElementById(id);
const productFilter = find("product");
const issueFilter = find("issue");
const queueList = find("queue-list");
const chart = find("trend-chart");
const legend = find("chart-legend");
const complaintSource = "https://www.consumerfinance.gov/data-research/consumer-complaints/search/detail/";
const pageSize = 8;
const number = new Intl.NumberFormat("en", { maximumFractionDigits: 1 });
const percent = new Intl.NumberFormat("en", { style: "percent", maximumFractionDigits: 1 });
const weekFormat = new Intl.DateTimeFormat("en", {
  year: "numeric", month: "short", day: "numeric", timeZone: "UTC"
});
const timestampFormat = new Intl.DateTimeFormat("en", {
  year: "numeric", month: "short", day: "numeric", hour: "2-digit",
  minute: "2-digit", second: "2-digit", hour12: false, timeZone: "UTC"
});

let report;
let selectedFlag;
let metric = "volume";
let page = 0;
let chartWidth = 0;
let chartRequest = 0;

function element(tag, text, className) {
  const result = document.createElement(tag);
  if (text !== undefined) result.textContent = text;
  if (className) result.className = className;
  return result;
}

function weekLabel(date) {
  return weekFormat.format(new Date(date + "T00:00:00Z"));
}

function timestampLabel(value) {
  const timestamp = new Date(value);
  return Number.isFinite(timestamp.valueOf()) ? timestampFormat.format(timestamp) + " UTC" : "Unavailable";
}

function format(value, formatter = number) {
  return Number.isFinite(value) ? formatter.format(value) : "—";
}

function weekKey(row) {
  return JSON.stringify([row.week_start_date, row.product, row.issue]);
}

function shortIssue(issue) {
  if (issue === "Struggling to pay your bill") return "Payment difficulty";
  return issue || "Unspecified issue";
}

function activeStep(id) {
  for (const anchor of document.querySelectorAll(".flow a")) {
    if (anchor.hash === "#" + id) anchor.setAttribute("aria-current", "step");
    else anchor.removeAttribute("aria-current");
  }
}

function loadOptions(select, values, placeholder) {
  const previous = select.value;
  select.replaceChildren(new Option(placeholder, ""));
  values.forEach((value) => select.add(new Option(value, value)));
  if (values.includes(previous)) select.value = previous;
}

function updateIssueOptions() {
  const issues = report.trends
    .filter((row) => !productFilter.value || row.product === productFilter.value)
    .map((row) => row.issue).filter(Boolean);
  loadOptions(issueFilter, [...new Set(issues)].sort(), "All issues");
}

function matchesFilters(row) {
  return (!productFilter.value || row.product === productFilter.value)
    && (!issueFilter.value || row.issue === issueFilter.value);
}

function describeFlag(flag) {
  const changes = [];
  if (flag.is_volume_spike && flag.baseline_4_complaints > 0) {
    changes.push(percent.format(flag.total_complaints / flag.baseline_4_complaints - 1) + " above expected volume");
  }
  if (flag.is_timely_response_drop) {
    const drop = (flag.baseline_4_timely_response_rate - flag.timely_response_rate) * 100;
    changes.push(number.format(drop) + " percentage points below expected");
  }
  return changes.join(" · ");
}

function renderQueue(flags) {
  find("flag-count").textContent = flags.length + (flags.length === 1 ? " flag" : " flags");
  queueList.replaceChildren();
  if (!flags.length) {
    queueList.append(element("p", "No flags to review.", "empty"));
    return;
  }
  let week;
  flags.forEach((flag) => {
    if (flag.week_start_date !== week) {
      week = flag.week_start_date;
      queueList.append(element("h3", "Week of " + weekLabel(week), "week-label"));
    }
    const button = element("button", undefined, "flag");
    button.type = "button";
    button.setAttribute("aria-pressed", String(weekKey(flag) === weekKey(selectedFlag)));
    button.setAttribute("aria-controls", "comparison trend evidence");
    button.append(
      element("strong", shortIssue(flag.issue)),
      element("small", flag.product),
      element("small", flag.is_volume_spike
        ? format(flag.total_complaints) + " complaints · " + format(flag.baseline_4_complaints) + " expected"
        : format(flag.timely_response_rate, percent) + " timely · " + format(flag.baseline_4_timely_response_rate, percent) + " expected"),
      element("small", describeFlag(flag), "delta")
    );
    button.addEventListener("click", () => {
      selectedFlag = flag;
      page = 0;
      metric = flag.is_volume_spike ? "volume" : "timely";
      for (const peer of queueList.querySelectorAll("button")) {
        peer.setAttribute("aria-pressed", String(peer === button));
      }
      activeStep("comparison");
      renderDetails();
      if (window.matchMedia("(max-width: 820px)").matches) find("detail-title").focus();
    });
    queueList.append(button);
  });
}

function comparisonGroup(title, actual, expected, change, rule) {
  const group = element("div", undefined, "comparison-group");
  const cards = element("div", undefined, "comparison-cards");
  for (const [label, value] of [["Observed", actual], ["Expected · 4-week baseline", expected], ["Difference", change]]) {
    const card = element("div", undefined, "stat");
    card.append(element("span", label), element("strong", value));
    cards.append(card);
  }
  group.append(element("h3", title), cards, element("p", rule, "rule"));
  return group;
}

function renderComparison() {
  const content = find("comparison-content");
  content.replaceChildren();
  find("detail-context").textContent = selectedFlag
    ? selectedFlag.product + " · Week of " + weekLabel(selectedFlag.week_start_date) : "";
  find("detail-title").textContent = selectedFlag ? shortIssue(selectedFlag.issue) : "Observed vs. expected";
  if (!selectedFlag) {
    content.append(element("p", "Select a flag to see the comparison.", "empty"));
    return;
  }
  const flag = selectedFlag;
  const body = element("div", undefined, "comparison-body");
  if (flag.is_volume_spike) {
    const difference = flag.total_complaints / flag.baseline_4_complaints - 1;
    body.append(comparisonGroup(
      "Complaint volume", format(flag.total_complaints), format(flag.baseline_4_complaints),
      "+" + format(difference, percent),
      "Flag rule: at least 20 complaints and 50% above the baseline."
    ));
  }
  if (flag.is_timely_response_drop) {
    const difference = (flag.timely_response_rate - flag.baseline_4_timely_response_rate) * 100;
    body.append(comparisonGroup(
      "Timely response", format(flag.timely_response_rate, percent), format(flag.baseline_4_timely_response_rate, percent),
      format(difference) + " pp",
      "Flag rule: at least 20 known responses and a drop of 10 percentage points or more."
    ));
  }
  if (flag.issue && shortIssue(flag.issue) !== flag.issue) {
    body.append(element("p", "CFPB issue: " + flag.issue, "rule"));
  }
  content.append(body);
}

function trendRows() {
  if (selectedFlag) {
    return report.trends.filter((row) => row.product === selectedFlag.product && row.issue === selectedFlag.issue)
      .sort((a, b) => a.week_start_date.localeCompare(b.week_start_date));
  }
  // Aggregate by week when no flag is selected. The rate uses the combined counts.
  const grouped = new Map();
  for (const row of report.trends.filter(matchesFilters)) {
    const week = row.week_start_date;
    if (!grouped.has(week)) {
      grouped.set(week, {
        week_start_date: week, total_complaints: 0, known_responses: 0,
        timely_responses: 0, is_mature: true
      });
    }
    const total = grouped.get(week);
    total.total_complaints += row.total_complaints;
    total.known_responses += row.known_responses;
    total.timely_responses += row.timely_responses;
    total.is_mature &&= row.is_mature === true;
  }
  return [...grouped.values()].map((row) => ({
    ...row, timely_response_rate: row.known_responses ? row.timely_responses / row.known_responses : null
  })).sort((a, b) => a.week_start_date.localeCompare(b.week_start_date));
}

function fillWeeklyGaps(rows) {
  if (!rows.length) return rows;

  const byDate = new Map(rows.map((row) => [row.week_start_date, row]));
  const weekMs = 7 * 24 * 60 * 60 * 1000;
  const firstWeek = Date.parse(rows[0].week_start_date + "T00:00:00Z");
  const lastWeek = Date.parse(rows.at(-1).week_start_date + "T00:00:00Z");
  const calendar = [];

  // A missing Monday gets a gap; an existing row can still contain a real zero.
  for (let week = firstWeek; week <= lastWeek; week += weekMs) {
    const date = new Date(week).toISOString().slice(0, 10);
    calendar.push(byDate.get(date) ?? { week_start_date: date, missing: true });
  }
  return calendar;
}

function makeTable(headings, rows) {
  const wrap = element("div", undefined, "table-wrap");
  const table = element("table");
  const header = table.createTHead().insertRow();
  for (const heading of headings) {
    const cell = element("th", heading);
    cell.scope = "col";
    header.append(cell);
  }
  const body = table.createTBody();
  for (const values of rows) {
    const row = body.insertRow();
    values.forEach((value, index) => {
      const cell = row.insertCell();
      cell.dataset.label = headings[index];
      if (typeof value === "string") cell.textContent = value;
      else cell.append(value);
    });
  }
  wrap.append(table);
  return wrap;
}

function renderTrendTable(rows, field, formatter, isRate) {
  if (chart.data) window.Plotly?.purge(chart);
  legend.hidden = true;
  chart.replaceChildren(makeTable(
    ["Week of", isRate ? "Timely response rate" : "Complaints", "Week status"],
    rows.map((row) => [
      weekLabel(row.week_start_date),
      format(row[field], formatter),
      row.missing ? "No data" : row.is_mature ? "Mature" : "Provisional"
    ])
  ));
}

function renderTrend() {
  const request = ++chartRequest;
  document.querySelectorAll("[data-metric]").forEach((button) => {
    button.setAttribute("aria-pressed", String(button.dataset.metric === metric));
  });
  const rows = fillWeeklyGaps(trendRows());
  const isRate = metric === "timely";
  const field = isRate ? "timely_response_rate" : "total_complaints";
  const formatter = isRate ? percent : number;
  const flag = selectedFlag;
  find("trend-context").textContent = flag
    ? flag.product + " · " + shortIssue(flag.issue)
    : [productFilter.value || "All products", issueFilter.value || "All issues"].join(" · ");

  if (!rows.some((row) => Number.isFinite(row[field]))) {
    if (chart.data) window.Plotly?.purge(chart);
    legend.hidden = true;
    chart.replaceChildren(element("p", "No weekly data for this metric.", "empty"));
    return;
  }
  if (!window.Plotly) {
    renderTrendTable(rows, field, formatter, isRate);
    return;
  }

  // Keep unavailable response rates as gaps and distinguish unsettled weeks.
  const dates = rows.map((row) => row.week_start_date);
  const hover = isRate ? "%{x|%b %d, %Y}<br>%{y:.1%} · %{customdata} known responses<extra>%{fullData.name}</extra>"
    : "%{x|%b %d, %Y}<br>%{y} complaints<extra>%{fullData.name}</extra>";
  const trace = (mature) => ({
    name: mature ? "Mature week" : "Provisional week",
    type: "scatter", mode: "lines+markers", x: dates,
    connectgaps: false,
    y: rows.map((row) => !row.missing && (row.is_mature === true) === mature ? row[field] : null),
    customdata: rows.map((row) => row.known_responses),
    marker: { size: 5, symbol: mature ? "circle" : "circle-open" },
    line: { color: mature ? "#34734f" : "#946115", width: 2, dash: mature ? "solid" : "dot" },
    hovertemplate: hover
  });
  const traces = [trace(true), trace(false)].filter((series) => series.y.some(Number.isFinite));
  if (flag) {
    const point = rows.find((row) => row.week_start_date === flag.week_start_date);
    if (point && Number.isFinite(point[field])) {
      traces.push({
        name: "Flagged week", type: "scatter", mode: "markers",
        x: [point.week_start_date], y: [point[field]], customdata: [point.known_responses],
        marker: { size: 10, color: "#a5512e" }, hovertemplate: hover
      });
    }
  }
  const expected = flag?.[isRate ? "baseline_4_timely_response_rate" : "baseline_4_complaints"];
  if (Number.isFinite(expected)) {
    traces.push({
      name: "Selected week's 4-week baseline", type: "scatter", mode: "lines",
      x: [dates[0], dates.at(-1)], y: [expected, expected],
      line: { color: "#54685d", dash: "dash", width: 1.5 }, hoverinfo: "skip"
    });
  }
  // Use the available card width. An HTML legend wraps below the chart.
  chartWidth = chart.clientWidth;
  if (!chartWidth) return;

  const legendStyles = ["", "provisional", "flagged", "baseline"];
  const legendNames = ["Mature week", "Provisional week", "Flagged week", "Selected week's 4-week baseline"];
  legend.replaceChildren(...traces.map((series) => {
    const item = element("span", undefined, "legend-item");
    item.append(element("span", undefined, "legend-mark " + legendStyles[legendNames.indexOf(series.name)]));
    item.append(element("span", series.name));
    return item;
  }));
  if (rows.some((row) => row.missing)) {
    legend.append(element("span", "Gaps indicate missing weeks.", "legend-item"));
  }
  legend.hidden = false;
  if (!chart.data) chart.replaceChildren();
  Promise.resolve(window.Plotly.react(chart, traces, {
    width: chartWidth,
    height: 235,
    margin: { t: 12, r: 11, b: 37, l: 50 },
    font: { family: "Segoe UI, sans-serif", size: 12, color: "#4d665b" },
    plot_bgcolor: "#fff", paper_bgcolor: "#fff", hovermode: "x",
    xaxis: { type: "date", showgrid: false, tickformat: "%b %Y", automargin: true, nticks: chartWidth < 430 ? 4 : 8 },
    yaxis: { rangemode: "tozero", tickformat: isRate ? ".0%" : ",d", gridcolor: "#e8eee9", automargin: true },
    showlegend: false
  }, { displayModeBar: false })).catch((error) => {
    if (request === chartRequest) renderTrendTable(rows, field, formatter, isRate);
    console.error(error);
  });
}

function complaintLink(id) {
  const link = element("a", id, "evidence-link");
  link.href = complaintSource + encodeURIComponent(id);
  link.target = "_blank";
  link.rel = "noopener noreferrer";
  link.title = "Open complaint " + id + " in the CFPB database";
  return link;
}

function renderEvidence() {
  const content = find("evidence-content");
  const controls = find("pagination");
  const rows = selectedFlag
    ? report.evidence.filter((row) => weekKey(row) === weekKey(selectedFlag)) : [];
  find("evidence-count").textContent = selectedFlag ? rows.length + " complaints" : "";
  controls.hidden = rows.length <= pageSize;
  if (!rows.length) {
    content.replaceChildren(element("p", selectedFlag ? "No complaint evidence for this flag." : "Select a flag to see its complaints.", "empty"));
    return;
  }

  const start = page * pageSize;
  const end = Math.min(start + pageSize, rows.length);
  const hasCompany = rows.some((row) => row.company || row.company_response);
  const headings = ["CFPB complaint"];
  if (hasCompany) headings.push("Company", "Company response");
  headings.push("Received by CFPB (UTC)");
  content.replaceChildren(makeTable(headings, rows.slice(start, end).map((row) => {
    const values = [complaintLink(row.complaint_id)];
    if (hasCompany) values.push(row.company || "—", row.company_response || "—");
    values.push(timestampLabel(row.date_received).replace(/ UTC$/, ""));
    return values;
  })));
  find("page-label").textContent = (start + 1) + "–" + end + " of " + rows.length;
  find("previous-page").disabled = page === 0;
  find("next-page").disabled = end === rows.length;
}

function renderDetails() {
  renderComparison();
  renderTrend();
  renderEvidence();
}

function applyFilters() {
  const flags = report.queue.filter(matchesFilters)
    .sort((a, b) => b.week_start_date.localeCompare(a.week_start_date)
      || a.product.localeCompare(b.product) || (a.issue || "").localeCompare(b.issue || ""));
  if (!selectedFlag || !flags.some((flag) => weekKey(flag) === weekKey(selectedFlag))) {
    selectedFlag = flags[0];
    metric = !selectedFlag || selectedFlag.is_volume_spike ? "volume" : "timely";
    page = 0;
  }
  find("reset-filters").disabled = !productFilter.value && !issueFilter.value;
  renderQueue(flags);
  renderDetails();
}

async function start() {
  const status = find("load-status");
  try {
    const response = await fetch("./report.json", { cache: "no-cache" });
    if (!response.ok) throw new Error("Report request failed (" + response.status + ").");
    report = await response.json();
    if (!report.meta?.report_batch_id || !["queue", "trends", "evidence"].every((key) => Array.isArray(report[key]))) {
      throw new Error("Unexpected report structure.");
    }
    const timestamp = find("report-time");
    timestamp.dateTime = report.meta.exported_at_utc || "";
    timestamp.textContent = timestampLabel(report.meta.exported_at_utc);

    loadOptions(productFilter, [...new Set(report.trends.map((row) => row.product))].sort(), "All products");
    updateIssueOptions();
    productFilter.disabled = issueFilter.disabled = false;
    find("workspace").hidden = false;
    status.hidden = true;
    applyFilters();
  } catch (error) {
    console.error(error);
    find("report-time").textContent = "Unavailable";
    status.hidden = false;
    status.classList.add("error");
    status.textContent = location.protocol === "file:"
      ? "Open this dashboard through a local web server so it can read report.json."
      : "The report could not be loaded. Refresh the page to try again.";
  }
}

document.querySelectorAll(".flow a").forEach((anchor) => {
  anchor.addEventListener("click", () => activeStep(anchor.hash.slice(1)));
});
document.querySelectorAll("[data-metric]").forEach((button) => {
  button.addEventListener("click", () => {
    metric = button.dataset.metric;
    activeStep("trend");
    renderTrend();
  });
});
productFilter.addEventListener("change", () => {
  updateIssueOptions();
  activeStep("review-queue");
  applyFilters();
});
issueFilter.addEventListener("change", () => {
  activeStep("review-queue");
  applyFilters();
});
find("reset-filters").addEventListener("click", () => {
  productFilter.value = issueFilter.value = "";
  updateIssueOptions();
  activeStep("review-queue");
  applyFilters();
});
find("previous-page").addEventListener("click", () => { page -= 1; activeStep("evidence"); renderEvidence(); });
find("next-page").addEventListener("click", () => { page += 1; activeStep("evidence"); renderEvidence(); });

// Grid widths can change without a window resize, for example in a split pane.
if (typeof ResizeObserver === "function") {
  const observer = new ResizeObserver(() => {
    if (report && chart.clientWidth && chart.clientWidth !== chartWidth && window.Plotly) {
      chartWidth = chart.clientWidth;
      requestAnimationFrame(renderTrend);
    }
  });
  observer.observe(find("trend-frame"));
}

start();
