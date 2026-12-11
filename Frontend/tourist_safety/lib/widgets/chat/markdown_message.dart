// Create new file: lib/widgets/chat/markdown_message.dart

import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:url_launcher/url_launcher.dart';

class MarkdownMessageWidget extends StatelessWidget {
  final String text;
  final bool isUser;

  /// false while an answer is still streaming in (cheaper to lay out); true otherwise.
  final bool selectable;

  const MarkdownMessageWidget({
    super.key,
    required this.text,
    required this.isUser,
    this.selectable = true,
  });

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      data: text,
      selectable: selectable,
      styleSheet: MarkdownStyleSheet(
        // Paragraph styling
        p: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontSize: 15,
          height: 1.5,
        ),
        
        // Headers
        h1: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
          height: 1.3,
        ),
        h2: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.bold,
          height: 1.3,
        ),
        h3: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        
        // Lists - CRITICAL FIX for bullet points
        listBullet: TextStyle(
          color: isUser ? Colors.white : AppColors.primary,
          fontSize: 15,
          height: 1.5,
        ),
        unorderedListAlign: WrapAlignment.start,
        listIndent: 20,
        
        // Code
        code: TextStyle(
          color: isUser ? Colors.white70 : AppColors.textSecondary,
          backgroundColor: isUser 
              ? Colors.white.withAlpha(26) 
              : AppColors.surface,
          fontSize: 13,
          fontFamily: 'monospace',
        ),
        codeblockDecoration: BoxDecoration(
          color: isUser 
              ? Colors.white.withAlpha(26) 
              : AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isUser 
                ? Colors.white.withAlpha(51) 
                : AppColors.border.withAlpha(77),
          ),
        ),
        codeblockPadding: const EdgeInsets.all(12),
        
        // Links
        a: TextStyle(
          color: isUser ? Colors.white : AppColors.primary,
          decoration: TextDecoration.underline,
        ),
        
        // Bold
        strong: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontWeight: FontWeight.bold,
        ),
        
        // Emphasis
        em: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontStyle: FontStyle.italic,
        ),
        
        // Block quotes
        blockquote: TextStyle(
          color: isUser 
              ? Colors.white.withAlpha(204) 
              : AppColors.textSecondary,
          fontSize: 14,
          fontStyle: FontStyle.italic,
        ),
        blockquoteDecoration: BoxDecoration(
          color: isUser 
              ? Colors.white.withAlpha(26) 
              : AppColors.primary.withAlpha(13),
          borderRadius: BorderRadius.circular(4),
          border: Border(
            left: BorderSide(
              color: isUser ? Colors.white : AppColors.primary,
              width: 3,
            ),
          ),
        ),
        blockquotePadding: const EdgeInsets.all(10),
        
        // Tables
        tableHead: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
          fontWeight: FontWeight.bold,
        ),
        tableBody: TextStyle(
          color: isUser ? Colors.white : AppColors.textPrimary,
        ),
        tableBorder: TableBorder.all(
          color: isUser 
              ? Colors.white.withAlpha(51) 
              : AppColors.border,
          width: 1,
        ),
        
        // Horizontal rules
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: isUser 
                  ? Colors.white.withAlpha(51) 
                  : AppColors.border,
              width: 1,
            ),
          ),
        ),
        
        // Checkbox
        checkbox: TextStyle(
          color: isUser ? Colors.white : AppColors.primary,
        ),
      ),
      
      // Handle link taps
      onTapLink: (text, href, title) async {
        if (href != null) {
          final uri = Uri.parse(href);
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        }
      },
    );
  }
}