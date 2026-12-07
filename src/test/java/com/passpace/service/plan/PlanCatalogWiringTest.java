package com.passpace.service.plan;

import com.passpace.constant.MajorType;
import com.passpace.controller.MultiGoalPlannerController;
import com.passpace.controller.MultiGoalPlannerController.CatalogResponse;
import com.passpace.controller.MultiGoalPlannerController.GoalCatalog;
import com.passpace.dto.ResponseDto;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.repository.ChatRepository;
import com.passpace.repository.StudyReferenceQuery;
import com.passpace.repository.UserStudyProfileQuery;
import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.AnnotationConfigApplicationContext;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;

import java.lang.reflect.Proxy;
import java.util.List;
import java.util.Map;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;

/** 카탈로그 조립을 컨트롤러에서 서비스로 옮긴 뒤의 연결 확인 (DB 없이, 조회 결과는 모두 빈 값) */
class PlanCatalogWiringTest {

    /** DB 에 연결하지 않는 JdbcTemplate: 자격증·저장값 조회가 모두 빈 결과 */
    static class EmptyJdbc extends JdbcTemplate {
        @Override
        public void afterPropertiesSet() {
        }

        @Override
        public List<Map<String, Object>> queryForList(String sql) {
            return List.of();
        }

        @Override
        public <T> List<T> query(String sql, RowMapper<T> rm, Object... args) {
            return List.of();
        }
    }

    /** 이 테스트에서 부르지 않는 저장소 자리만 채운다 */
    private static <T> T unused(Class<T> type) {
        return type.cast(Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[]{type}, (proxy, method, args) -> {
            throw new UnsupportedOperationException(method.getName());
        }));
    }

    @Test
    void 컨트롤러와_카탈로그_서비스가_스프링에서_연결되고_같은_카탈로그를_돌려준다() {
        JwtPrincipal user = new JwtPrincipal(1L, "test", "테스트", MajorType.NON_MAJOR, "USER");
        try (AnnotationConfigApplicationContext ctx = new AnnotationConfigApplicationContext()) {
            ctx.registerBean(JdbcTemplate.class, EmptyJdbc::new);
            ctx.registerBean(UserStudyProfileQuery.class, () -> id -> Optional.empty());
            ctx.registerBean(StudyReferenceQuery.class, () -> unused(StudyReferenceQuery.class));
            ctx.registerBean(ChatRepository.class, () -> unused(ChatRepository.class));
            ctx.register(BasePlanCatalogService.class, PlanCatalogService.class, MultiGoalPlannerController.class);
            ctx.refresh();

            CatalogResponse base = ctx.getBean(BasePlanCatalogService.class).catalog(user);
            // 컨트롤러는 서비스 결과를 {status, code, data} 로 감싸기만 한다
            CatalogResponse fromController = (CatalogResponse) ((ResponseDto<?>) ctx.getBean(MultiGoalPlannerController.class)
                    .catalog(user).getBody()).getData();
            assertThat(fromController).isEqualTo(base);
            assertThat(base.goals()).extracting(GoalCatalog::certificationName)
                    .containsExactlyElementsOf(MultiGoalPlannerController.supportedGoalNames());

            // 후기 기반 카탈로그는 기본 카탈로그 위에 안내 한 줄만 더한다 (후기 통계가 없을 때)
            CatalogResponse reviewBased = ctx.getBean(PlanCatalogService.class).catalog(user);
            assertThat(reviewBased.goals()).isEqualTo(base.goals());
            assertThat(reviewBased.notices()).hasSize(base.notices().size() + 1).endsWith(base.notices().toArray(String[]::new));
            assertThat(reviewBased.loginMajor()).isEqualTo("NON_MAJOR");
        }
    }
}
