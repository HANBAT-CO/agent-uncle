# 에이전트 작업 규칙

사입삼춘(Agent Uncle) Flutter 앱. 문서와 커밋 설명은 한국어로 쓴다. 실행·서버 구성은 [README](README.md)를 본다.

## 앱 UI

공통 화면 요소는 `lib/core/ui/app_ui.dart`에서 가져온다. 기존 화면 동작, 접근성과 한국어 줄바꿈을 유지하고, 화면 변경에는 관련 위젯 테스트를 추가한다. Flutter 위젯과 앱 공통 컴포넌트를 필요에 따라 조합한다.

## 검사

```sh
flutter analyze --no-pub
flutter test --no-pub
```
