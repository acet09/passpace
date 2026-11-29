package com.passpace.repository;

import com.passpace.dto.collect.CollectDtos.DbStatus;
import com.passpace.dto.collect.CollectDtos.TableCount;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.ArrayList;
import java.util.List;

/**
 * [용성] 관리자 화면용 DB 점검: 연결 성공/실패 + 테이블별 행 수 + 비어 있는 테이블 목록.
 * 비밀번호·접속 주소는 화면에 내보내지 않는다 (DB 이름·버전만).
 * [11-29] 어느 서버·DB에 붙어 있는지는 주소 대신 종류(serverKind·dbKind)로만 알려 준다.
 */
@Component
public class DbStatusChecker {

    private final JdbcTemplate jdbc;

    public DbStatusChecker(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public DbStatus check() {
        long t0 = System.currentTimeMillis();
        DataSource ds = jdbc.getDataSource();
        String version;
        String dbKind;
        try (Connection c = ds.getConnection()) {
            if (!c.isValid(3)) {
                return fail(t0, "연결은 열렸지만 응답이 없습니다 (isValid 실패)");
            }
            DatabaseMetaData md = c.getMetaData();
            version = md.getDatabaseProductName() + " " + md.getDatabaseProductVersion();
            dbKind = dbKind(md.getURL());
        } catch (Exception e) {
            return fail(t0, rootMessage(e));
        }
        try {
            String db = jdbc.queryForObject("SELECT DATABASE()", String.class);
            List<String> names = jdbc.queryForList(
                    "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE' ORDER BY TABLE_NAME",
                    String.class);
            List<TableCount> tables = new ArrayList<>();
            List<String> empty = new ArrayList<>();
            for (String name : names) {
                if (!name.matches("[A-Za-z0-9_]+")) continue;          // 이름 검증 후에만 쿼리에 넣는다
                Long n = jdbc.queryForObject("SELECT COUNT(*) FROM `" + name + "`", Long.class);
                long rows = n == null ? 0 : n;
                tables.add(new TableCount(name, rows));
                if (rows == 0) empty.add(name);
            }
            return new DbStatus(true, db, version, System.currentTimeMillis() - t0, null, tables.size(), tables, empty,
                    SERVER_KIND, dbKind);
        } catch (Exception e) {
            return new DbStatus(true, null, version, System.currentTimeMillis() - t0,
                    "연결은 됐지만 테이블 조회 실패: " + rootMessage(e), 0, List.of(), List.of(), SERVER_KIND, dbKind);
        }
    }

    private static DbStatus fail(long t0, String msg) {
        return new DbStatus(false, null, null, System.currentTimeMillis() - t0, msg, 0, List.of(), List.of(), SERVER_KIND, null);
    }

    /** 도커 컨테이너 안에서 돌면 /.dockerenv 파일이 있다 */
    static final String SERVER_KIND = Files.exists(Path.of("/.dockerenv")) ? "DOCKER" : "LOCAL";

    private static final Pattern HOST_PORT = Pattern.compile("^jdbc:[a-z]+://([^/:?;,]+)(?::(\\d+))?");

    /** JDBC 주소 → TEAM(도커 DB: 컨테이너 이름 db, 포트 8132, Tailscale 100.x) / LOCAL(localhost) / OTHER */
    static String dbKind(String jdbcUrl) {
        if (jdbcUrl == null) return null;
        Matcher m = HOST_PORT.matcher(jdbcUrl.trim());
        if (!m.find()) return "OTHER";
        String host = m.group(1).toLowerCase();
        String port = m.group(2);
        if (host.equals("db") || "8132".equals(port) || host.startsWith("100.")) return "TEAM";
        if (host.equals("localhost") || host.equals("127.0.0.1") || host.equals("::1")) return "LOCAL";
        return "OTHER";
    }

    private static String rootMessage(Throwable e) {
        Throwable t = e;
        while (t.getCause() != null && t.getCause() != t) t = t.getCause();
        return t.getClass().getSimpleName() + ": " + t.getMessage();
    }
}
