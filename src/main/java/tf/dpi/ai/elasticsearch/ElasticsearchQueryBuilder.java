package tf.dpi.ai.elasticsearch;

import co.elastic.clients.elasticsearch._types.FieldValue;
import co.elastic.clients.elasticsearch._types.SortOptions;
import co.elastic.clients.elasticsearch._types.SortOrder;
import co.elastic.clients.elasticsearch._types.query_dsl.BoolQuery;
import co.elastic.clients.elasticsearch._types.query_dsl.Query;
import co.elastic.clients.elasticsearch.core.SearchRequest;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import tf.dpi.ai.model.LogLevel;

/** Builds read-only search requests. Pure: no I/O, so it is unit-testable without a cluster. */
public class ElasticsearchQueryBuilder {

    private final ElasticsearchProperties props;

    public ElasticsearchQueryBuilder(ElasticsearchProperties props) {
        this.props = props;
    }

    /** Time-window / filter query used for incremental ingestion and ad-hoc lookups. */
    public Query filterQuery(ReadRequest r) {
        ElasticsearchProperties.Fields f = props.fields();
        BoolQuery.Builder bool = new BoolQuery.Builder();

        List<String> resume = r.resumeKey();
        Instant from = resume.isEmpty() ? r.afterTimestamp() : Instant.ofEpochMilli(Long.parseLong(resume.get(0)));
        if (from != null || r.until() != null) {
            bool.filter(q -> q.range(rq -> rq.date(d -> {
                d.field(f.timestamp());
                if (from != null) {
                    d.gte(from.toString());
                }
                if (r.until() != null) {
                    d.lt(r.until().toString());
                }
                return d;
            })));
        }
        if (resume.size() > 1) {
            bool.mustNot(q -> q.ids(i -> i.values(resume.subList(1, resume.size()))));
        }
        if (r.minLevel() != null) {
            List<FieldValue> levels = levelSpellings(r.minLevel());
            bool.filter(q -> q.terms(t -> t.field(kw(f.level())).terms(tv -> tv.value(levels))));
        }
        if (!r.services().isEmpty()) {
            bool.filter(q -> q.terms(t -> t.field(kw(f.service())).terms(tv -> tv.value(values(r.services())))));
        }
        if (!r.hosts().isEmpty()) {
            bool.filter(q -> q.terms(t -> t.field(kw(f.host())).terms(tv -> tv.value(values(r.hosts())))));
        }
        if (r.traceId() != null && !r.traceId().isBlank()) {
            bool.filter(q -> q.term(t -> t.field(kw(f.traceId())).value(r.traceId())));
        }
        if (r.errorCode() != null && !r.errorCode().isBlank()) {
            if (f.errorCode().isBlank()) {
                // the documents have no error-code field: the code only exists inside the message text
                bool.filter(q -> q.matchPhrase(mp -> mp.field(f.message()).query(r.errorCode())));
            } else {
                bool.filter(q -> q.term(t -> t.field(kw(f.errorCode())).value(r.errorCode())));
            }
        }
        return Query.of(q -> q.bool(bool.build()));
    }

    /**
     * Filter fields are matched on their exact-value sub-field (default {@code .keyword}); the main field is analysed text in a
     * dynamically mapped index, where a term such as {@code regproc-notifier} would never match.
     */
    private String kw(String field) {
        return field + props.keywordSuffix();
    }

    /**
     * Page request ordered by timestamp only. Elasticsearch 8 refuses to sort on {@code _id} by default and the documents have
     * no other unique sortable field, so a page resumes at the last timestamp and excludes the ids already read there.
     */
    public SearchRequest pageRequest(ReadRequest r) {
        Query query = filterQuery(r);
        return SearchRequest.of(s -> s.index(props.indexPattern())
                .size(r.size())
                .trackTotalHits(t -> t.enabled(false))
                .query(query)
                .sort(byTimestamp()));
    }

    /** Context lookup: same trace, otherwise same service+host, within the window around the anchor. */
    public SearchRequest contextRequest(String service, String host, String traceId, Instant anchor) {
        ElasticsearchProperties.Fields f = props.fields();
        Instant from = anchor.minus(props.contextBefore());
        Instant to = anchor.plus(props.contextAfter()).plus(Duration.ofMillis(1));
        BoolQuery.Builder bool = new BoolQuery.Builder();
        bool.filter(q -> q.range(rq -> rq.date(d -> d.field(f.timestamp()).gte(from.toString()).lt(to.toString()))));
        if (traceId != null && !traceId.isBlank()) {
            bool.filter(q -> q.term(t -> t.field(kw(f.traceId())).value(traceId)));
        } else {
            bool.filter(q -> q.term(t -> t.field(kw(f.service())).value(service)));
            if (host != null && !host.isBlank()) {
                bool.filter(q -> q.term(t -> t.field(kw(f.host())).value(host)));
            }
        }
        Query query = Query.of(q -> q.bool(bool.build()));
        return SearchRequest.of(s -> s.index(props.indexPattern())
                .size(props.maxContextEvents())
                .trackTotalHits(t -> t.enabled(false))
                .query(query)
                .sort(byTimestamp()));
    }

    private SortOptions byTimestamp() {
        return SortOptions.of(s -> s.field(f -> f.field(props.fields().timestamp()).order(SortOrder.Asc)));
    }

    private static List<FieldValue> values(Set<String> raw) {
        List<FieldValue> out = new ArrayList<>(raw.size());
        for (String v : raw) {
            out.add(FieldValue.of(v));
        }
        return out;
    }

    /** Level fields are free text in practice, so match the common casings of each level at or above the minimum. */
    static List<FieldValue> levelSpellings(LogLevel min) {
        Set<String> spellings = new LinkedHashSet<>();
        for (LogLevel l : LogLevel.values()) {
            if (l.atLeast(min)) {
                String upper = l.name();
                spellings.add(upper);
                spellings.add(upper.toLowerCase(Locale.ROOT));
                spellings.add(upper.charAt(0) + upper.substring(1).toLowerCase(Locale.ROOT));
                if (l == LogLevel.WARN) {
                    spellings.add("WARNING");
                    spellings.add("warning");
                }
            }
        }
        return values(spellings);
    }
}
