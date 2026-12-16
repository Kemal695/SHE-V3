package et.she.v3.assistant;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Robi semantic-interpretation settings ({@code she.assistant.llm.*}).
 *
 * <p>The key is read from the environment and never from a checked-in default.
 * When it is absent the endpoint answers 503 {@code ASSISTANT_UNAVAILABLE} and
 * the app silently keeps using its built-in grammar — the assistant must never
 * be dead because a cloud credential is missing.</p>
 */
@ConfigurationProperties(prefix = "she.assistant")
public record AssistantProperties(Llm llm) {

    public record Llm(
            boolean enabled,
            String baseUrl,
            String apiKey,
            String model,
            int timeoutMs,
            double temperature
    ) {
        /** True when a request can actually be made. */
        public boolean configured() {
            return enabled
                    && apiKey != null && !apiKey.isBlank()
                    && baseUrl != null && !baseUrl.isBlank();
        }

        public int effectiveTimeoutMs() {
            return timeoutMs <= 0 ? 4000 : timeoutMs;
        }

        public double effectiveTemperature() {
            return temperature;
        }
    }
}
