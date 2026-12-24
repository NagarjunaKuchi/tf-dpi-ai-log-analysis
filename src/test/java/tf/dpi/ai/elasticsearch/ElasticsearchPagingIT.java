package tf.dpi.ai.elasticsearch;

import static org.assertj.core.api.Assertions.assertThat;

import co.elastic.clients.elasticsearch.ElasticsearchClient;
import co.elastic.clients.elasticsearch._types.Refresh;
import com.fasterxml.jackson.databind.ObjectMapper;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.elasticsearch.client.RestClient;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.boot.context.properties.bind.Binder;
import org.springframework.boot.context.properties.source.MapConfigurationPropertySource;
import tf.dpi.ai.model.LogEvent;
import tf.dpi.ai.model.LogLevel;

/** Paging against a real cluster with default settings (DPI_TEST_ES_URL); uses its own index and deletes it afterwards. */
@EnabledIfEnvironmentVariable(named = "DPI_TEST_ES_URL", matches = ".+")
class ElasticsearchPagingIT {

    private static final Instant T0 = Instant.parse("2026-11-07T10:00:00.123Z");

    private final String index = "dpi-it-" + UUID.randomUUID();
    private RestClient rest;
    private ElasticsearchClient client;
    private ElasticsearchLogReader reader;

    @BeforeEach
    void setUp() {
        ElasticsearchProperties props = new Binder(new MapConfigurationPropertySource(Map.of(
                "dpi.elasticsearch.uris", System.getenv("DPI_TEST_ES_URL"), "dpi.elasticsearch.index-pattern", index)))
                .bind("dpi.elasticsearch", ElasticsearchProperties.class).get();
        var config = new ElasticsearchClientConfiguration();
        rest = config.elasticsearchRestClient(props);
        client = config.elasticsearchClient(rest, new ObjectMapper());
        reader = new ElasticsearchLogReader(client, new ElasticsearchQueryBuilder(props),
                new ElasticsearchLogMapper(props.fields(), props.mapping()), props, new SimpleMeterRegistry());
    }

    @AfterEach
    void tearDown() throws Exception {
        client.indices().delete(d -> d.index(index).ignoreUnavailable(true));
        rest.close();
    }

    private void index(String id, Instant at) throws Exception {
        client.index(i -> i.index(index).id(id).refresh(Refresh.True).document(Map.of("@timestamp", at.toString(),
                "level", "ERROR", "message", "boom " + id, "kubernetes", Map.of("container_name", "svc", "pod_name", "svc-1"))));
    }

    /** Reads to the end with two documents per page, appending ids to {@code seen}; returns the key to resume from. */
    private List<String> drain(List<String> key, List<String> seen) {
        for (int i = 0; i < 20; i++) {
            LogPage page = reader.readPage(new ReadRequest(T0.minusSeconds(60), key, null, LogLevel.WARN, Set.of(), Set.of(),
                    null, null, 2));
            page.events().stream().map(LogEvent::id).forEach(seen::add);
            if (page.isEmpty()) {
                return key;
            }
            key = page.lastSortKey();
        }
        throw new AssertionError("paging does not terminate");
    }

    @Test
    void readsEveryDocumentOnceEvenWhenManyShareOneMillisecond() throws Exception {
        index("before", T0.minusMillis(1));
        for (int i = 0; i < 7; i++) {
            index("same-" + i, T0);
        }
        index("after", T0.plusMillis(1));

        List<String> seen = new ArrayList<>();
        drain(List.of(), seen);

        assertThat(seen).hasSize(9).doesNotHaveDuplicates().startsWith("before").endsWith("after");
    }

    @Test
    void aLaterRunPicksUpNewDocumentsIncludingTheCheckpointMillisecond() throws Exception {
        index("a", T0);
        index("b", T0);
        List<String> key = drain(List.of(), new ArrayList<>());
        index("late", T0);
        index("next", T0.plusSeconds(1));

        List<String> seen = new ArrayList<>();
        drain(key, seen);

        assertThat(seen).containsExactly("late", "next");
    }

    @Test
    void contextLookupWorksOnADefaultCluster() throws Exception {
        index("a", T0);
        index("b", T0.plusSeconds(5));
        assertThat(reader.fetchContext("svc", "svc-1", "", T0)).extracting(LogEvent::id).containsExactly("a", "b");
    }
}
