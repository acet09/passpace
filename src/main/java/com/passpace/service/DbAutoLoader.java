package com.passpace.service;

import org.springframework.boot.context.event.ApplicationEnvironmentPreparedEvent;
import org.springframework.context.ApplicationListener;
import org.springframework.core.env.Environment;

import java.io.BufferedReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.Statement;

/**
 * [용성 · 12-05] 서버 시작 직전에 DB를 자동으로 준비한다.
 *
 * 1) 접속 주소에 적힌 DB(passpace_merged)가 없으면 만든다.
 * 2) 그 DB에 표가 하나도 없으면 db/01_schema.sql(표 만들기) → db/02_data.sql(데이터) 순서로 한 번 넣는다.
 *
 * 표가 하나라도 있으면 아무것도 하지 않는다. (이미 쓰는 DB는 건드리지 않는다)
 * 자동으로 안 될 때는 같은 두 파일을 DBeaver 등에서 01 → 02 순서로 직접 실행하면 결과가 같다.
 * 02_data.sql 이 없으면 표만 만든다. 끄려면 application-local.yml 에 passpace.db.auto-load: false 를 적는다.
 * 등록: resources/META-INF/spring.factories (공통 시작 파일 PasspaceApplication 은 고치지 않는다)
 */
public class DbAutoLoader implements ApplicationListener<ApplicationEnvironmentPreparedEvent> {

    /** 서버를 어느 폴더에서 실행하든 찾도록 db 폴더 후보를 여러 개 둔다. */
    private static final String[] DB_DIRS = {"db", "server/db", "../db"};
    private static final String SCHEMA_FILE = "01_schema.sql", DATA_FILE = "02_data.sql";

    @Override
    public void onApplicationEvent(ApplicationEnvironmentPreparedEvent event) {
        Environment env = event.getEnvironment();
        if (!env.getProperty("passpace.db.auto-load", Boolean.class, true)) {
            return;
        }
        String url = env.getProperty("spring.datasource.url");
        String user = env.getProperty("spring.datasource.username");
        String password = env.getProperty("spring.datasource.password");
        if (url == null || !url.startsWith("jdbc:mariadb:")) {
            return;
        }
        String connectUrl = url.contains("createDatabaseIfNotExist")
                ? url
                : url + (url.contains("?") ? "&" : "?") + "createDatabaseIfNotExist=true";

        try (Connection con = DriverManager.getConnection(connectUrl, user, password)) {
            if (countTables(con) > 0) {
                return;                       // 이미 표가 있는 DB: 건드리지 않는다
            }
            Path schema = find(SCHEMA_FILE), data = find(DATA_FILE);
            if (schema == null) {
                log("DB에 표가 없고 db/" + SCHEMA_FILE + " 도 찾지 못했습니다. 서버를 프로젝트 폴더에서 실행했는지 확인하세요.");
                return;
            }
            log("빈 DB입니다. " + schema.toAbsolutePath() + (data == null ? " 만 넣습니다 (" + DATA_FILE + " 없음 → 표만 생성)"
                    : " 와 " + DATA_FILE + " 를 넣습니다 (1~2분 걸립니다)"));
            long started = System.currentTimeMillis();
            try {
                int statements = runDump(con, schema);
                if (data != null) statements += runDump(con, data);
                log("DB 준비 완료: 표 " + countTables(con) + "개, 명령 " + statements + "개, "
                        + (System.currentTimeMillis() - started) / 1000 + "초");
            } catch (Exception e) {
                log("DB 준비 실패: " + e.getMessage());
                // 반쯤 들어간 표를 지워 다음 실행 때 처음부터 다시 넣게 한다
                if (dropAllTables(con)) {
                    log("넣다 만 표를 지웠습니다. 원인을 고친 뒤 서버를 다시 실행하거나, db/" + SCHEMA_FILE + " → db/" + DATA_FILE
                            + " 를 직접 실행하세요.");
                } else {
                    log("넣다 만 표를 지우지 못했습니다. db/" + SCHEMA_FILE + " → db/" + DATA_FILE + " 를 직접 실행하세요 (01 이 표를 지우고 새로 만듭니다).");
                }
            }
        } catch (Exception e) {
            log("DB에 접속하지 못해 자동 준비를 건너뜁니다: " + e.getMessage());
            log("MariaDB가 켜져 있는지, application-local.yml 의 DB 계정·비밀번호가 맞는지 확인하세요.");
        }
    }

    private static Path find(String fileName) {
        for (String dir : DB_DIRS) {
            Path p = Paths.get(dir, fileName);
            if (Files.isRegularFile(p)) {
                return p;
            }
        }
        return null;
    }

    private static int countTables(Connection con) throws Exception {
        try (Statement st = con.createStatement();
             ResultSet rs = st.executeQuery(
                     "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE()")) {
            rs.next();
            return rs.getInt(1);
        }
    }

    /**
     * mariadb-dump 가 만든 파일을 한 명령씩 실행한다.
     * 명령은 줄 끝이 ';' 인 곳에서 끝난다. (글 안의 줄바꿈은 덤프가 \n 으로 바꿔 두므로 줄 끝 ';' 는 명령 끝뿐이다)
     * CREATE DATABASE / USE 는 건너뛴다. 접속 주소에 적힌 DB에 넣기 위해서다.
     */
    private static int runDump(Connection con, Path dump) throws Exception {
        int count = 0;
        con.setAutoCommit(false);
        try (BufferedReader reader = Files.newBufferedReader(dump, StandardCharsets.UTF_8);
             Statement st = con.createStatement()) {
            StringBuilder sql = new StringBuilder();
            String line;
            while ((line = reader.readLine()) != null) {
                if (sql.length() == 0) {
                    String head = line.trim();
                    if (head.isEmpty() || head.startsWith("--") || head.startsWith("/*M!999999")
                            || head.startsWith("CREATE DATABASE") || head.startsWith("USE ")
                            || head.startsWith("LOCK TABLES") || head.startsWith("UNLOCK TABLES")) {
                        continue;
                    }
                }
                sql.append(line).append('\n');
                if (line.endsWith(";")) {
                    st.execute(sql.toString());
                    sql.setLength(0);
                    count++;
                }
            }
            con.commit();
        } finally {
            con.setAutoCommit(true);
        }
        return count;
    }

    private static boolean dropAllTables(Connection con) {
        try (Statement st = con.createStatement()) {
            st.execute("UNLOCK TABLES");      // 덤프의 LOCK TABLES 도중에 실패했을 수 있다
            st.execute("SET FOREIGN_KEY_CHECKS=0");
            java.util.List<String> names = new java.util.ArrayList<>();
            try (ResultSet rs = st.executeQuery(
                    "SELECT table_name FROM information_schema.tables WHERE table_schema = DATABASE()")) {
                while (rs.next()) {
                    names.add(rs.getString(1));
                }
            }
            for (String name : names) {
                st.execute("DROP TABLE IF EXISTS `" + name + "`");
            }
            st.execute("SET FOREIGN_KEY_CHECKS=1");
            return true;
        } catch (Exception e) {
            return false;                     // 지우지 못해도 서버 시작은 계속한다
        }
    }

    private static void log(String message) {
        System.out.println("[PASS PACE DB 자동 준비] " + message);
    }
}
