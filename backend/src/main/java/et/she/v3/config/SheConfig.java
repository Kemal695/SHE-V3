package et.she.v3.config;

import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Configuration;

/**
 * Bind {@link SheProperties} + {@link SheBootstrapProperties} and provide
 * shared beans.
 */
@Configuration
@EnableConfigurationProperties({SheProperties.class, SheBootstrapProperties.class})
public class SheConfig {
}
